// reports.mjs FOLDER [ADDRESS [SHOTS]]: a private report of a hole in a real browser: written, talked about, its state changed by Forgejo's scripts (which button
// was pressed counts), a draft kept, published, and what a visitor sees each time. Needs chromium and node; FOLDER is for the browser's profile, SHOTS for pictures.
import {spawn} from 'node:child_process'; import {rmSync,writeFileSync} from 'node:fs'; import {createHmac} from 'node:crypto';
const prof=process.argv[2]+'/profile', port=9379, SHOTS=process.argv[4], B=process.argv[3]||'http://localhost:3018';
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
 await c('Emulation.setDeviceMetricsOverride',{width:1300,height:900,deviceScaleFactor:1,mobile:false});
 const shot=async n=>{if(!SHOTS)return;await c('Emulation.setDeviceMetricsOverride',{width:1200,height:Math.min(3200,await js('document.documentElement.scrollHeight')),deviceScaleFactor:1,mobile:false});const r=await c('Page.captureScreenshot',{format:'png'});writeFileSync(SHOTS+'/'+n+'.png',Buffer.from(r.result.data,'base64'))};
 const click=(sel)=>js(`(e=>{if(!e)return false;e.click();return true})(document.querySelector(${JSON.stringify(sel)}))`), S='/drew/sample/security';
 const put=async(f,k,v)=>fill(`form[action$="${f}"] [name=${k}]`,v), press=async(n,sel)=>{ok(n+': there is a button',await click(sel));await wait(1800);await lost(n)};
 const name='A hole, tried in a browser '+Date.now(); await login(); await go(B+S); await lost('the page');
 ok('the tab is there',await till(`!!document.querySelector('a.active.item[href$="/security"]')`,'the tab')); await shot('overview-before');
 if(await js(`document.querySelector('[name=takes_reports]').value=='on'`)){await press('switched on','form[action$="/security/settings"] button')} ok('reports are on',await js(`document.querySelector('[name=takes_reports]').value=='off'`));
 await go(B+S+'/new'); await put('/new','title',name); await js(`(e=>{e.value='3';e.dispatchEvent(new Event('change',{bubbles:true}))})(document.querySelector('form[action$="/new"] [name=severity]'))`); await put('/new','affected','before 1.2'); await put('/new','content','Whoever **asks twice** gets in.\n\n1. ask\n2. ask again');
 await shot('new'); await press('a report','form[action$="/new"] .text.right > button.primary'); const at_=await js('location.pathname'); ok('its page is shown',new RegExp('^'+S+'/[^/]+$').test(at_)&&at_!=S+'/new'&&(await js(text)).includes(name),at_);
 await put('/comments','content','Seen, thank you.'); await press('a word','form[action$="/comments"] .text.right > button.primary'); ok('it is shown',(await js(text)).includes('Seen, thank you.'));
 for(const [v,word] of [['accepted','ccepted'],['closed','losed'],['open','pen']]){await press('made '+v,`form[action$="/state"] button[value=${v}]`);ok('the page says '+v,(await js(`document.querySelector('.repository.security h2 + p .label').innerText`)||'').includes(word),await js(`document.querySelector('.repository.security h2 + p .label').innerText`))}
 await put('/publish','fixed','1.2'); await put('/publish','content','Asking twice let strangers in. **Update to 1.2.**'); await shot('report');
 await press('a draft','form[action$="/publish"] button[value=save]'); ok('a draft is kept, not published',(await js(`document.querySelector('#public-fixed').value`))=='1.2'&&await js(`!!document.querySelector('button[value=publish]')`));
 await out(); await go(B+S); ok('a visitor sees nothing of it',!(await js(text)).includes(name)); await go(B+at_); ok('nor its page',!(await js('document.body.innerText')).includes(name));
 await login(); await go(B+at_); await press('published','form[action$="/publish"] button[value=publish]'); ok('it is public',await js(`!document.querySelector('button[value=publish]')`));
 await out(); await go(B+S); ok('a visitor sees it in the list',(await js(text)).includes(name)); await shot('overview-public'); await js(`[...document.querySelectorAll('.page-content a')].find(a=>a.textContent==${JSON.stringify(name)}).click()`); await wait(1200); await lost('its page for everybody'); ok('what is public is there',(await js(text)).includes('Update to 1.2')); ok('what is private isn\'t',!(await js('document.body.innerText')).match(/asks twice|Seen, thank you/)); await shot('advisory');
}catch(e){ok('no error',false,e.stack)}
ch.kill(); console.log(fails+' failed'); process.exit(fails?1:0);
