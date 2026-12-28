// forms.mjs FOLDER [ADDRESS]: forms in a real browser, sent by Forgejo's own scripts, which curl and the other tests don't run: an issue, a comment,
// closing, opening again. Needs chromium and node, and a fresh port; FOLDER is for the browser's profile.
import {spawn} from 'node:child_process'; import {rmSync} from 'node:fs'; import {createHmac} from 'node:crypto';
const prof=process.argv[2]+'/profile', port=9378, B=process.argv[3]||'http://localhost:3018';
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
 for(const d of ['Page','Runtime','Log','Network'])await c(d+'.enable');
 const login=async()=>{await go(B+'/user/login');await js(`document.querySelector('[name=user_name]').value='drew';document.querySelector('[name=password]').value='reference-Pass1';document.querySelector('form [name=password]').form.submit()`);await wait(500)};
 const out=()=>c('Network.clearBrowserCookies');
 const at=(p,n)=>till(`location.pathname==${JSON.stringify(p)}&&document.readyState=="complete"`,n);
 const text='document.querySelector(".page-content")?.innerText||""', lost=async n=>ok(n+': no 404',!(await js('document.title')).includes('Not Found')&&!(await js(text)).includes('Page Not Found'),await js('location.href+" "+document.title'));
 const fill=(at,s)=>js(`(e=>{e.value=${JSON.stringify(s)};e.dispatchEvent(new Event('input',{bubbles:true}));e.dispatchEvent(new Event('change',{bubbles:true}))})(document.querySelector(${JSON.stringify(at)}))`);
 const name='Written in a browser '+Date.now(); await login(); await go(B+'/drew/sample/issues/new');
 await fill('#issue_title,[name=title]',name); await fill('form#new-issue textarea[name=content], textarea[name=content]','By a real one.'); await js(`document.querySelector('#new-issue button.primary, form.comment button.primary').click()`);
 await wait(2500); await lost('a new issue'); ok('its page is shown',/^\/drew\/sample\/issues\/[0-9]+$/.test(await js('location.pathname'))&&(await js(text)).includes(name),await js('location.href')+' '+log.join('|'));
 const page=(await js(`[...document.querySelectorAll('a')].length`),await js('location.href')).includes('fetch-redirect')?null:await js('location.href');
 if(page){
  await fill('#comment-form textarea[name=content]','A remark by a browser'); await js(`document.querySelector('#comment-form button.primary').click()`);
  await wait(2500); await lost('a comment'); ok('it is shown, and gone to',(await js('location.hash')).startsWith('#issuecomment-')&&(await js(text)).includes('A remark by a browser'),await js('location.href'));
  for(const [n,word] of [['closing','Closed'],['opening again','Open']]){await js(`document.querySelector('#status-button').click()`);await wait(2500);await lost(n);ok(n+': the page says so',(await js(`document.querySelector('.issue-state-label')?.innerText||''`)).trim()==word,await js(`location.href+' '+document.querySelector('.issue-state-label')?.innerText`))}
 }
 console.log('browser log:',[...new Set(log)].join('\n  '));
}catch(e){ok('no error',false,e.stack)}
ch.kill(); console.log(fails+' failed'); process.exit(fails?1:0);
