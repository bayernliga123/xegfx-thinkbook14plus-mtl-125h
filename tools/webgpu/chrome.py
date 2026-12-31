# chrome.py <page.html> <seconds> [text for @QUERY@]: the same page in a headless Chrome with a throw-away profile; prints what the page logs
import http.server,subprocess,sys,tempfile,threading,os,time,shutil
page,secs,query=sys.argv[1],float(sys.argv[2]),(sys.argv[3] if len(sys.argv)>3 else ''); html=open(page).read().replace('@QUERY@',query).encode(); end=threading.Event()
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(s): s.send_response(200); s.send_header('Content-Type','text/html; charset=utf-8'); s.end_headers(); s.wfile.write(html if s.path=='/' else b'')
    def do_POST(s):
        t=s.rfile.read(int(s.headers.get('Content-Length',0))).decode(errors='replace'); print(t,flush=True); s.send_response(204); s.end_headers()
        if t.startswith('DONE'): end.set()
    def log_message(s,*a): pass
v=http.server.ThreadingHTTPServer(('127.0.0.1',0),H); threading.Thread(target=v.serve_forever,daemon=True).start(); prof=tempfile.mkdtemp(prefix='chrome-wgpu.')
p=subprocess.Popen(['/Applications/Google Chrome.app/Contents/MacOS/Google Chrome','--headless=new',f'--user-data-dir={prof}','--no-first-run','--no-default-browser-check','--disable-background-networking','--disable-component-update','--disable-sync','--disable-default-apps','--use-mock-keychain','--password-store=basic','--disable-background-timer-throttling','--disable-renderer-backgrounding',*os.environ.get('CHROME_FLAGS','').split(),f'http://127.0.0.1:{v.server_port}/'],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
ok=end.wait(secs); p.terminate()
try: p.wait(10)
except subprocess.TimeoutExpired: p.kill()
shutil.rmtree(prof,ignore_errors=True); print('' if ok else 'TIMEOUT'); sys.exit(0 if ok else 2)
