// key.mjs FOLDER: a security key in a real browser, through the pages' own script: Chromium headless with a made-up key, by its debugging port.
// Needs chromium and node, a fresh port started with FORGERBIL_INI=test/browser/root.ini; FOLDER is for its profile.
import {spawn} from 'node:child_process'; import {rmSync} from 'node:fs'; import {createHmac} from 'node:crypto';
const prof=process.argv[2]+'/profile', port=9377, B='http://localhost:3018', S=B+'/user/settings/security';
rmSync(prof,{recursive:true,force:true});
const ch=spawn('/usr/bin/chromium',['--headless=new','--disable-gpu','--no-first-run','--password-store=basic','--disable-extensions',`--user-data-dir=${prof}`,`--remote-debugging-port=${port}`,'about:blank'],{stdio:'ignore'});
const wait=ms=>new Promise(r=>setTimeout(r,ms)); let fails=0; const ok=(n,x,m='')=>{if(!x)fails++;console.log(x?'ok':'FAILED',n,x?'':m)};
setTimeout(()=>{console.log('FAILED: took too long');ch.kill();process.exit(1)},55000);
try{
 let t; for(let i=0;i<50&&!t;i++){await wait(200);try{t=(await(await fetch(`http://localhost:${port}/json`)).json()).find(x=>x.type=='page')}catch{}}
 const ws=new WebSocket(t.webSocketDebuggerUrl); await new Promise(r=>ws.onopen=r); let id=0; const w={}, log=[];
 ws.onmessage=m=>{m=JSON.parse(m.data); if(m.method=='Page.javascriptDialogOpening'){console.log('  dialog:',m.params.message);c('Page.handleJavaScriptDialog',{accept:true})} if(m.id)w[m.id](m); else if(m.method=='Runtime.exceptionThrown')log.push(JSON.stringify(m.params.exceptionDetails).slice(0,300)); else if(m.method=='Log.entryAdded')log.push(m.params.entry.text+' '+(m.params.entry.url||''))};
 const c=(method,params={})=>new Promise(r=>{w[++id]=r;setTimeout(()=>{r({late:1})},4000).unref();ws.send(JSON.stringify({id,method,params}))}).then(r=>{if(r.late||r.error)console.log('  late or wrong:',method,JSON.stringify(r.error||''),JSON.stringify(params).slice(0,120));return r});
 const js=async e=>{const r=(await c('Runtime.evaluate',{expression:e,awaitPromise:true,returnByValue:true})).result; return r?.result?.value};
 const till=async(e,n)=>{for(let i=0;i<40;i++){if(await js(e))return true;await wait(150)}ok(n,false,await js('location.href+" "+document.body.innerText.slice(0,400)'));return false};
 const go=async u=>{await c('Page.navigate',{url:u});await wait(300);await till('document.readyState=="complete"','loads '+u)};
 for(const d of ['Page','Runtime','Log','Network','WebAuthn'])await c(d+'.enable');
 const login=async()=>{await go(B+'/user/login');await js(`document.querySelector('[name=user_name]').value='robin';document.querySelector('[name=password]').value='reference-Pass1';document.querySelector('form [name=password]').form.submit()`);await wait(500)};
 const out=()=>c('Network.clearBrowserCookies');
 const at=(p,n)=>till(`location.pathname==${JSON.stringify(p)}&&document.readyState=="complete"`,n);
 const a=(await c('WebAuthn.addVirtualAuthenticator',{options:{protocol:'ctap2',transport:'usb',hasUserVerification:true,isUserVerified:true,automaticPresenceSimulation:true}})).result.authenticatorId;
 await login(); await go(S); await js(`document.querySelector('#nickname').value='Browser key';document.querySelector('#register-webauthn').click()`);
 await wait(1500); await at('/user/settings/security','after registering'); ok('the key is on the page',await js(`document.body.innerText.includes('Browser key')`),log.join('|'));
 ok('the browser has one',(await c('WebAuthn.getCredentials',{authenticatorId:a})).result.credentials.length==1);
 for(const n of [1,2]){await out();await login();await wait(1500);ok('signed in with the key, time '+n,!(await js('location.pathname')).includes('/user/')&&await js(`document.body.innerText.length>0`)&&await js(`fetch('/user/settings').then(r=>!r.redirected&&r.status==200)`),await js('location.href')+' '+log.join('|'))}
 await c('WebAuthn.setAutomaticPresenceSimulation',{authenticatorId:a,enabled:false}); await out(); await login(); await wait(800);
 ok('without a touch it waits',(await js('location.pathname'))=='/user/webauthn'&&await js(`fetch('/user/settings').then(r=>r.redirected)`)); await c('WebAuthn.setAutomaticPresenceSimulation',{authenticatorId:a,enabled:true}); await wait(1200);
 await c('WebAuthn.removeVirtualAuthenticator',{authenticatorId:a}); await c('WebAuthn.addVirtualAuthenticator',{options:{protocol:'ctap2',transport:'usb',automaticPresenceSimulation:true}}); await out(); await login(); await wait(1500);
 ok('another key does not',await js(`fetch('/user/settings').then(r=>r.redirected)`),await js('location.href')); ok('and the page says so',await js(`(e=>!!e&&e.offsetParent!==null)(document.querySelector('#webauthn-error'))`),await js('document.body.innerText.slice(0,300)'));
 console.log('browser log:',[...new Set(log)].join('\n  '));
}catch(e){ok('no error',false,e.stack)}
ch.kill(); console.log(fails+' failed'); process.exit(fails?1:0);
