// lanes-keeper: keeps a program running in a terminal of its own while Lanes comes and goes.
//
//   lanes-keeper run    DIR KEY PROGRAM [ARGUMENTS…]   start it, and show it here
//   lanes-keeper attach DIR KEY                        show one that's already running
//
// "run" starts a keeper in the background. It owns the program's terminal, and listens on DIR/KEY.sock
// (DIR is private to the person). What runs in Lanes is only a window onto it: when that closes,
// because Lanes quit, crashed or was updated, the program doesn't notice. DIR/KEY.pid holds the
// program's process id and the keeper's. Both files go when the program ends.
//
// Nothing that passes through is stored on disk or looked at, except to remember which terminal
// modes are on (mouse, pasting, keys), so a new window can be set up the same way.

#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <termios.h>
#include <unistd.h>
#include <util.h>

enum { RECENT = 256 * 1024, FRAME = 16 * 1024, WAITING_MAX = 1024 * 1024 };
enum { CANT_CONNECT = 125 };

// MARK: Messages between a window and the keeper: a letter, a length, the bytes.

static int write_all(int fd, const void *data, size_t n) {
    const char *p = data;
    while (n > 0) {
        ssize_t w = write(fd, p, n);
        if (w > 0) { p += w; n -= (size_t)w; continue; }
        if (w < 0 && errno == EINTR) continue;
        if (w < 0 && errno == EAGAIN) { struct pollfd f = { fd, POLLOUT, 0 }; if (poll(&f, 1, 5000) <= 0) return -1; continue; }
        return -1;
    }
    return 0;
}

static int send_frame(int fd, char kind, const void *data, uint32_t n) {
    char head[5] = { kind, (char)(n >> 24), (char)(n >> 16), (char)(n >> 8), (char)n };
    return write_all(fd, head, 5) || (n && write_all(fd, data, n)) ? -1 : 0;
}

typedef struct { char *data; size_t length, room; } Buffer;

static void add(Buffer *b, const void *data, size_t n) {
    if (b->length + n > b->room) {
        size_t room = (b->length + n) * 2 + 1024;
        char *grown = realloc(b->data, room);
        if (!grown) return;
        b->data = grown;
        b->room = room;
    }
    memcpy(b->data + b->length, data, n);
    b->length += n;
}

static void drop(Buffer *b, size_t n) {
    memmove(b->data, b->data + n, b->length - n);
    b->length -= n;
}

/// The first whole message in the buffer: its length on the wire, or 0 when it isn't all there.
static size_t whole_frame(const Buffer *b, char *kind, const char **body, uint32_t *n) {
    if (b->length < 5) return 0;
    const unsigned char *h = (const unsigned char *)b->data;
    *kind = b->data[0];
    *n = (uint32_t)h[1] << 24 | (uint32_t)h[2] << 16 | (uint32_t)h[3] << 8 | h[4];
    if (*n > 8 * 1024 * 1024) return SIZE_MAX;
    if (b->length < 5 + (size_t)*n) return 0;
    *body = b->data + 5;
    return 5 + (size_t)*n;
}

// MARK: What a new window needs to know

static char recent[RECENT];
static size_t recent_length;
static int recent_cut;

static void remember(const char *data, size_t n) {
    if (n >= RECENT) { data += n - RECENT; n = RECENT; recent_length = 0; recent_cut = 1; }
    if (recent_length + n > RECENT) {
        size_t gone = recent_length + n - RECENT;
        memmove(recent, recent + gone, recent_length - gone);
        recent_length -= gone;
        recent_cut = 1;
    }
    memcpy(recent + recent_length, data, n);
    recent_length += n;
}

static const int modes[] = { 1, 1000, 1002, 1003, 1004, 1005, 1006, 1007, 1049, 2004, 2031 };
enum { MODES = sizeof modes / sizeof *modes };
static char mode_on[MODES];
static int cursor_hidden;
static int keys[16], keys_depth;           // Kitty keyboard flags, a stack
static char status_line[600], title_line[600];

static void take_csi(const char *s, size_t n) {
    char last = s[n - 1];
    if (s[0] == '?' && (last == 'h' || last == 'l')) {
        for (const char *p = s + 1; p < s + n;) {
            int v = atoi(p);
            if (v == 25) cursor_hidden = last == 'l';
            for (int i = 0; i < MODES; i++) if (modes[i] == v) mode_on[i] = last == 'h';
            while (p < s + n && *p != ';') p++;
            p++;
        }
    } else if (last == 'u' && s[0] == '>') {
        if (keys_depth < 16) keys[keys_depth++] = atoi(s + 1);
    } else if (last == 'u' && s[0] == '<') {
        int count = n > 2 ? atoi(s + 1) : 1;
        if (count < 0) count = 0;
        keys_depth = count >= keys_depth ? 0 : keys_depth - count;
    } else if (last == 'u' && s[0] == '=') {
        if (!keys_depth) keys_depth = 1;
        keys[keys_depth - 1] = atoi(s + 1);
    }
}

static void take_osc(const char *s, size_t n) {
    char *into = !strncmp(s, "7501;", 5) ? status_line : (!strncmp(s, "0;", 2) || !strncmp(s, "2;", 2)) ? title_line : NULL;
    if (into && n < 590) snprintf(into, 600, "\x1b]%.*s\x07", (int)n, s);
}

/// Follows the program's output just far enough to see modes being switched.
static void watch(const char *data, size_t n) {
    static enum { TEXT, ESCAPE, CSI, OSC, OSC_ESCAPE } state;
    static char held[600];
    static size_t length;
    for (size_t i = 0; i < n; i++) {
        char c = data[i];
        switch (state) {
        case TEXT: if (c == 0x1b) state = ESCAPE; break;
        case ESCAPE:
            length = 0;
            state = c == '[' ? CSI : c == ']' ? OSC : c == 0x1b ? ESCAPE : TEXT;
            break;
        case CSI:
            if (length < sizeof held - 1) held[length++] = c;
            if (c >= 0x40 && c <= 0x7e) { held[length] = 0; take_csi(held, length); state = TEXT; }
            else if (c == 0x1b) state = ESCAPE;
            break;
        case OSC:
            if (c == 0x07) { held[length] = 0; take_osc(held, length); state = TEXT; }
            else if (c == 0x1b) state = OSC_ESCAPE;
            else if (length < sizeof held - 1) held[length++] = c;
            break;
        case OSC_ESCAPE:
            held[length] = 0;
            if (c == '\\') { take_osc(held, length); state = TEXT; } else { length = 0; state = c == '[' ? CSI : TEXT; }
            break;
        }
    }
}

/// Whether a sequence only draws. The rest was for the moment it was written: a question to the
/// terminal (its answer would reach the program as typing), the clipboard, a notification, how it's doing.
static int only_draws(const char *s, size_t n) {
    char last = s[n - 1];
    if (s[1] == ']') return n > 4 && s[2] == '8' && s[3] == ';';
    if (s[1] == 'P') return 0;
    return !(last == 'c' || last == 'n' || last == 't' || last == 'p' || (last == 'q' && s[2] == '>') || (last == 'u' && s[2] == '?'));
}

/// Where the sequence that starts at `s` ends, or 0 when it isn't all there.
static size_t sequence_end(const char *s, size_t n) {
    if (n < 2) return 0;
    if (s[1] == '[') { for (size_t i = 2; i < n; i++) if (s[i] >= 0x40 && s[i] <= 0x7e) return i + 1; return 0; }
    if (s[1] != ']' && s[1] != 'P') return 2;
    for (size_t i = 2; i < n; i++) {
        if (s[i] == 0x07 && s[1] == ']') return i + 1;
        if (s[i] == 0x1b) return i + 1 < n && s[i + 1] == '\\' ? i + 2 : i;
    }
    return 0;
}

/// What a window that connects late is sent first: the latest output, then the modes that are on.
static void set_up(Buffer *out) {
    size_t from = 0;
    if (recent_cut) while (from < recent_length && recent[from++] != '\n') {}
    for (size_t at = from; at < recent_length;) {
        size_t n = 1;
        if (recent[at] == 0x1b) {
            n = sequence_end(recent + at, recent_length - at);
            if (!n) break;
            if (n < 2 || recent[at + 1] == '[' || recent[at + 1] == ']' || recent[at + 1] == 'P') {
                if (n > 2 && only_draws(recent + at, n)) add(out, recent + at, n);
                at += n;
                continue;
            }
        } else while (at + n < recent_length && recent[at + n] != 0x1b) n++;
        add(out, recent + at, n);
        at += n;
    }
    char text[64];
    for (int i = 0; i < MODES; i++) if (mode_on[i]) add(out, text, (size_t)snprintf(text, sizeof text, "\x1b[?%dh", modes[i]));
    if (recent_cut) for (int i = 0; i < keys_depth; i++) add(out, text, (size_t)snprintf(text, sizeof text, "\x1b[>%du", keys[i]));
    if (cursor_hidden) add(out, "\x1b[?25l", 6);
    add(out, title_line, strlen(title_line));
    add(out, status_line, strlen(status_line));
}

// MARK: The keeper

static int go_to(const char *dir) {
    struct stat info;
    // Only a folder of the person's own, closed to everyone else.
    if (stat(dir, &info) || !S_ISDIR(info.st_mode) || info.st_uid != getuid() || (info.st_mode & 077)) return -1;
    return chdir(dir);
}

static void address(struct sockaddr_un *a, const char *key) {
    memset(a, 0, sizeof *a);
    a->sun_family = AF_UNIX;
    // A short name in the current folder: the whole path can be longer than a socket allows.
    snprintf(a->sun_path, sizeof a->sun_path, "%s.sock", key);
}

static void keep(int master, pid_t child, int listener, const char *key) {
    int client = -1, over = 0;
    // The window that started this is still on its way: a program can end before it arrives, and
    // how it ended is kept for it.
    int awaited = 1;
    char ending[6] = { 'X', 0, 0, 0, 1, 0 };
    Buffer in = { 0 }, out = { 0 }, typed = { 0 };
    struct winsize size = { 0 };
    char data[FRAME];
    fcntl(master, F_SETFL, O_NONBLOCK);

    while (!over || out.length || awaited) {
        struct pollfd f[3] = {
            // A window that can't keep up slows the program down, as a terminal does. No window: never.
            // What's typed goes in as the program takes it, while its output goes on.
            { over || (out.length > WAITING_MAX && !typed.length) ? -1 : master,
              (short)((out.length > WAITING_MAX ? 0 : POLLIN) | (typed.length ? POLLOUT : 0)), 0 },
            { over && !awaited ? -1 : listener, POLLIN, 0 },
            { client, (short)((typed.length > WAITING_MAX ? 0 : POLLIN) | (out.length ? POLLOUT : 0)), 0 },
        };
        if (poll(f, 3, over ? 3000 : -1) <= 0) { if (over) break; continue; }

        if (f[0].revents & POLLOUT) {
            ssize_t w = write(master, typed.data, typed.length);
            if (w > 0) drop(&typed, (size_t)w);
        }
        if (f[0].revents & ~POLLOUT) {
            ssize_t n = read(master, data, sizeof data);
            if (n > 0) {
                remember(data, (size_t)n);
                watch(data, (size_t)n);
                if (client >= 0) { char h[5] = { 'O', 0, 0, (char)(n >> 8), (char)n }; add(&out, h, 5); add(&out, data, (size_t)n); }
            } else if (n == 0 || (errno != EAGAIN && errno != EINTR)) {
                // The program and everything it left in this terminal are gone.
                int status = 0;
                waitpid(child, &status, 0);
                unsigned char code = WIFEXITED(status) ? (unsigned char)WEXITSTATUS(status) : (unsigned char)(128 + WTERMSIG(status));
                over = 1;
                ending[5] = (char)code;
                if (client >= 0) add(&out, ending, 6); else if (!awaited) break;
            }
        }
        if (f[1].revents) {
            int next = accept(listener, NULL, NULL);
            if (next >= 0) {
                // The newest window has it; an older one closes.
                if (client >= 0) close(client);
                client = next;
                in.length = out.length = 0;
                size.ws_col = 0;
                fcntl(client, F_SETFL, O_NONBLOCK);
                fcntl(client, F_SETFD, FD_CLOEXEC);
                Buffer first = { 0 };
                set_up(&first);
                for (size_t at = 0; at < first.length; at += FRAME) {
                    size_t n = first.length - at < FRAME ? first.length - at : FRAME;
                    char h[5] = { 'O', 0, 0, (char)(n >> 8), (char)n };
                    add(&out, h, 5);
                    add(&out, first.data + at, n);
                }
                free(first.data);
                awaited = 0;
                if (over) add(&out, ending, 6);
                continue;
            }
        }
        if (client < 0) continue;
        int gone = 0;
        if (f[2].revents & POLLOUT) {
            ssize_t w = write(client, out.data, out.length);
            if (w > 0) drop(&out, (size_t)w); else if (w < 0 && errno != EAGAIN && errno != EINTR) gone = 1;
        }
        if (f[2].revents & (POLLIN | POLLHUP | POLLERR)) {
            ssize_t n = read(client, data, sizeof data);
            if (n > 0) add(&in, data, (size_t)n); else if (n == 0 || (errno != EAGAIN && errno != EINTR)) gone = 1;
            char kind;
            const char *body;
            uint32_t length;
            size_t whole;
            while (!gone && (whole = whole_frame(&in, &kind, &body, &length))) {
                if (whole == SIZE_MAX) { gone = 1; break; }
                if (kind == 'D') {
                    if (!over) add(&typed, body, length);
                } else if (kind == 'W' && length == sizeof(struct winsize)) {
                    struct winsize now;
                    memcpy(&now, body, sizeof now);
                    if (size.ws_col == 0 && now.ws_col > 2) {
                        // A new window: a change of size and back makes the program draw itself again.
                        struct winsize other = now;
                        other.ws_col--;
                        ioctl(master, TIOCSWINSZ, &other);
                        usleep(60 * 1000);
                    }
                    size = now;
                    ioctl(master, TIOCSWINSZ, &now);
                }
                drop(&in, whole);
            }
        }
        if (gone) { close(client); client = -1; in.length = out.length = 0; if (over) break; }
    }
    char name[300];
    snprintf(name, sizeof name, "%s.sock", key);
    unlink(name);
    snprintf(name, sizeof name, "%s.pid", key);
    unlink(name);
}

// MARK: The window

static volatile sig_atomic_t resized;
static void on_resize(int s) { (void)s; resized = 1; }
static struct termios before;
static int raw;
static void put_back(void) { if (raw) tcsetattr(0, TCSANOW, &before); }

static int attach(const char *dir, const char *key) {
    if (go_to(dir)) { fprintf(stderr, "lanes-keeper: %s isn't a private folder\n", dir); return CANT_CONNECT; }
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    struct sockaddr_un a;
    address(&a, key);
    if (fd < 0 || connect(fd, (struct sockaddr *)&a, sizeof a)) return CANT_CONNECT;
    signal(SIGPIPE, SIG_IGN);
    struct sigaction resize = { .sa_handler = on_resize };
    sigaction(SIGWINCH, &resize, NULL);
    if (tcgetattr(0, &before) == 0) {
        struct termios t = before;
        cfmakeraw(&t);
        tcsetattr(0, TCSANOW, &t);
        raw = 1;
        atexit(put_back);
    }
    resized = 1;
    Buffer in = { 0 };
    char data[FRAME];
    // Once nothing can be sent, the program's last words and how it ended may still be waiting here.
    int typing = 1, heard = 1;
    for (;;) {
        if (resized) {
            resized = 0;
            struct winsize size;
            if (heard && ioctl(0, TIOCGWINSZ, &size) == 0 && send_frame(fd, 'W', &size, sizeof size)) heard = 0;
        }
        struct pollfd f[2] = { { typing ? 0 : -1, POLLIN, 0 }, { fd, POLLIN, 0 } };
        if (poll(f, 2, -1) < 0) { if (errno == EINTR) continue; return 1; }
        if (f[0].revents) {
            ssize_t n = read(0, data, sizeof data);
            if (n > 0) { if (heard && send_frame(fd, 'D', data, (uint32_t)n)) heard = 0; }
            // Lanes is gone: leave quietly. The program stays.
            else if (n == 0 || errno != EINTR) { if (raw) return 0; typing = 0; }
        }
        if (f[1].revents) {
            ssize_t n = read(fd, data, sizeof data);
            if (n < 0 && errno == EINTR) continue;
            if (n <= 0) return 0;
            add(&in, data, (size_t)n);
            char kind;
            const char *body;
            uint32_t length;
            size_t whole;
            while ((whole = whole_frame(&in, &kind, &body, &length))) {
                if (whole == SIZE_MAX) return 1;
                if (kind == 'O' && write_all(1, body, length)) return 0;
                if (kind == 'X') return length ? (unsigned char)body[0] : 0;
                drop(&in, whole);
            }
        }
    }
}

static int run(const char *dir, const char *key, char **program) {
    int here = open(".", O_RDONLY);
    int ready[2];
    if (pipe(ready)) return CANT_CONNECT;
    struct winsize size = { .ws_row = 24, .ws_col = 80 };
    ioctl(0, TIOCGWINSZ, &size);
    struct termios settings;
    int has_settings = tcgetattr(0, &settings) == 0;

    pid_t first = fork();
    if (first < 0) return CANT_CONNECT;
    if (first == 0) {
        close(ready[0]);
        // A session of its own, and no parent to be ended with.
        setsid();
        if (fork() != 0) _exit(0);
        signal(SIGHUP, SIG_IGN);
        signal(SIGINT, SIG_IGN);
        signal(SIGPIPE, SIG_IGN);
        umask(077);
        if (go_to(dir)) _exit(1);
        struct sockaddr_un a;
        address(&a, key);
        int listener = socket(AF_UNIX, SOCK_STREAM, 0);
        fcntl(listener, F_SETFD, FD_CLOEXEC);
        fcntl(ready[1], F_SETFD, FD_CLOEXEC);
        unlink(a.sun_path);
        if (listener < 0 || bind(listener, (struct sockaddr *)&a, sizeof a) || listen(listener, 4)) _exit(1);
        int master;
        pid_t child = forkpty(&master, NULL, has_settings ? &settings : NULL, &size);
        if (child < 0) _exit(1);
        if (child == 0) {
            umask(022);
            signal(SIGHUP, SIG_DFL);
            signal(SIGINT, SIG_DFL);
            signal(SIGPIPE, SIG_DFL);
            if (here >= 0) { fchdir(here); close(here); }
            execvp(program[0], program);
            fprintf(stderr, "Lanes couldn't start %s: %s\r\n", program[0], strerror(errno));
            _exit(127);
        }
        if (here >= 0) close(here);
        fcntl(master, F_SETFD, FD_CLOEXEC);
        char name[300], text[64];
        snprintf(name, sizeof name, "%s.pid", key);
        int pids = open(name, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0600);
        int n = snprintf(text, sizeof text, "%d %d\n", child, getpid());
        if (pids >= 0) { write_all(pids, text, (size_t)n); close(pids); }
        int nowhere = open("/dev/null", O_RDWR);
        for (int fd = 0; fd < 3; fd++) dup2(nowhere, fd);
        if (nowhere > 2) close(nowhere);
        write(ready[1], "k", 1);
        close(ready[1]);
        keep(master, child, listener, key);
        _exit(0);
    }
    close(ready[1]);
    if (here >= 0) close(here);
    waitpid(first, NULL, 0);
    char ok = 0;
    while (read(ready[0], &ok, 1) < 0 && errno == EINTR) {}
    close(ready[0]);
    if (ok != 'k') { fprintf(stderr, "lanes-keeper couldn't start in %s\r\n", dir); return CANT_CONNECT; }
    return attach(dir, key);
}

static int plain_key(const char *s) {
    size_t n = strlen(s);
    if (n == 0 || n > 64) return 0;
    for (; *s; s++) if (!((*s >= 'a' && *s <= 'z') || (*s >= 'A' && *s <= 'Z') || (*s >= '0' && *s <= '9') || *s == '-')) return 0;
    return 1;
}

int main(int count, char **arguments) {
    if (count >= 5 && !strcmp(arguments[1], "run") && plain_key(arguments[3])) return run(arguments[2], arguments[3], arguments + 4);
    if (count == 4 && !strcmp(arguments[1], "attach") && plain_key(arguments[3])) return attach(arguments[2], arguments[3]);
    fprintf(stderr, "usage: lanes-keeper run DIR KEY PROGRAM [ARGUMENTS]\n       lanes-keeper attach DIR KEY\n");
    return 2;
}
