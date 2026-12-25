import Foundation

/// Notices when the files a shell reads as it starts have changed (`~/.zshrc`, `/etc/paths`…), so
/// Lanes reads the shell's settings again for the next session, without being quit. Only the files'
/// dates and sizes are looked at.
public enum ShellStartupFiles {
    public static func files(home: URL) -> [URL] {
        let inHome = [".zshenv", ".zprofile", ".zshrc", ".zlogin", ".bash_profile", ".bash_login", ".profile", ".bashrc",
                      ".config/fish/config.fish", ".config/fish/fish_variables", ".tcshrc", ".cshrc", ".login"]
        return inHome.map { home.appendingPathComponent($0) }
            + ["/etc/paths", "/etc/paths.d", "/etc/zshenv", "/etc/zprofile", "/etc/zshrc", "/etc/profile", "/etc/bashrc"]
                .map { URL(fileURLWithPath: $0) }
    }

    /// Changes whenever one of the files does, or comes or goes. Links are followed, for
    /// people who keep these files in a dotfiles folder.
    public static func fingerprint(home: URL) -> String {
        files(home: home).map { file in
            var info = stat()
            guard stat(file.path, &info) == 0 else { return "-" }
            return "\(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec):\(info.st_size)"
        }.joined(separator: "|")
    }
}
