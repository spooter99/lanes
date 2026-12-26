#!/usr/bin/python3 -I
"""A pretend model on this Mac, for trying the real agents without an account or the internet.

It answers like OpenAI's chat completions (Grok's custom models) and like the Gemini API (Antigravity's
GOOGLE_GEMINI_BASE_URL). What it says comes from a file of plays: {"a phrase in the message": [answer, …]},
one answer for each time the agent asks. An answer is {"say", "think", "call"+"args" or "calls", "error"+"body", "pace", "wait" (seconds first), "id" (of its call)}.

    pretend-model.py plays.json      prints the port it listens on, and ends with its input
"""
import json,os,re,sys,threading,time
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
heard=[]
def words(content): return content if isinstance(content,str) else ''.join(p.get('text','') for p in content or [] if isinstance(p,dict))
def answer(texts,asked):
    """The play of the latest message that has one, and how far it is: `asked` counts the answers after a place."""
    plays=json.load(open(sys.argv[1]))
    for at in range(len(texts)-1,-1,-1):
        for phrase,steps in plays.items():
            if phrase in texts[at]: n=asked(at); return steps[n] if n<len(steps) else {'say':'All done.'}
    return {'say':'Hello from the pretend model.'}
class Model(BaseHTTPRequestHandler):
    protocol_version='HTTP/1.1'
    def log_message(self,*_): pass
    def whole(self,code,thing):
        data=json.dumps(thing).encode(); self.send_response(code); self.send_header('content-type','application/json'); self.send_header('content-length',str(len(data))); self.end_headers(); self.wfile.write(data)
    def do_GET(self): self.whole(200,{'heard':heard} if self.path=='/heard' else {'data':[],'models':[]})
    def do_POST(self):
        body=json.loads(self.rfile.read(int(self.headers.get('content-length') or 0)) or b'{}'); heard.append(json.dumps(body)); del heard[:-20]
        if 'chat/completions' in self.path: self.openai(body)
        elif 'enerateContent' in self.path: self.gemini(body)
        else: self.whole(404,{'error':{'message':'not here'}})
    def events(self,all,pace):
        self.send_response(200); self.send_header('content-type','text/event-stream'); self.send_header('connection','close'); self.end_headers(); self.close_connection=True
        for one in all: self.wfile.write(b'data: '+(one if isinstance(one,bytes) else json.dumps(one).encode())+b'\n\n'); self.wfile.flush(); time.sleep(pace)
    def openai(self,body):
        said=body.get('messages',[]); own=len(body.get('tools') or [])>1
        step=answer([words(m.get('content')) if m['role']=='user' else '' for m in said],lambda at:sum(m['role']=='assistant' for m in said[at+1:])) if own else {'say':'A name for it'}
        time.sleep(step.get('wait',0))
        if 'error' in step: return self.whole(step['error'],step['body'])
        calls=step.get('calls') or ([step] if 'call' in step else []); used={'prompt_tokens':12000,'completion_tokens':40,'total_tokens':12040}
        made=[{'index':i,'id':step.get('id') or f'call_{time.time_ns()}_{i}','type':'function','function':{'name':c['call'],'arguments':json.dumps(c['args'])}} for i,c in enumerate(calls)]
        base={'id':'x','created':1,'model':body.get('model')}
        if not body.get('stream'): return self.whole(200,{**base,'object':'chat.completion','choices':[{'index':0,'message':{'role':'assistant','content':step.get('say','')},'finish_reason':'stop'}],'usage':used})
        def delta(d,end=None): return {**base,'object':'chat.completion.chunk','choices':[{'index':0,'delta':d,'finish_reason':end}]}
        self.events([delta({'role':'assistant','content':''})]+[delta({'reasoning_content':w}) for w in re.findall(r'\S+\s*',step.get('think',''))]+[delta({'content':w}) for w in re.findall(r'\S+\s*',step.get('say',''))]
                    +[delta({'tool_calls':[m]}) for m in made]+[delta({},'tool_calls' if made else 'stop'),{**base,'object':'chat.completion.chunk','choices':[],'usage':used},b'[DONE]'],step.get('pace',.005))
    def gemini(self,body):
        said=body.get('contents',[]); text=lambda c:''.join(p.get('text','') for p in c.get('parts',[]))
        def asked(at):
            n=0; was=False
            for c in said[at+1:]: now=any('functionResponse' in p for p in c.get('parts',[])); n+=now and not was; was=now
            return n
        step=answer([text(c) if c.get('role')=='user' else '' for c in said],asked) if body.get('tools') else {'say':'A name for it'}
        time.sleep(step.get('wait',0))
        if 'error' in step: return self.whole(step['error'],step['body'])
        calls=step.get('calls') or ([step] if 'call' in step else [])
        parts=([[{'text':step['think'],'thought':True}]] if 'think' in step else [])+[[{'text':w}] for w in re.findall(r'\S+\s*',step.get('say',''))]
        if calls: parts.append([{'functionCall':{'id':f'fc{time.time_ns()}_{i}','name':c['call'],'args':c['args']}} for i,c in enumerate(calls)])
        def out(p,end=None): return {'candidates':[{'content':{'role':'model','parts':p},'index':0,**({'finishReason':end} if end else {})}],'usageMetadata':{'promptTokenCount':12000,'candidatesTokenCount':40,'totalTokenCount':12040}}
        if 'stream' not in self.path: return self.whole(200,out(sum(parts,[]),'STOP'))
        self.events([out(p,'STOP' if i==len(parts)-1 else None) for i,p in enumerate(parts)],step.get('pace',.01))
class Server(ThreadingHTTPServer): daemon_threads=True
server=Server(('127.0.0.1',0),Model); print(server.server_port,flush=True)
threading.Thread(target=server.serve_forever,daemon=True).start()
sys.stdin.read()
