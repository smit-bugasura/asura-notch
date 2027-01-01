/* For both pages */
const $=i=>document.getElementById(i),all=(q,r=document)=>[...r.querySelectorAll(q)],still=matchMedia('(prefers-reduced-motion:reduce)').matches;
const head=(pic,title,proj,sub)=>`<div class="top"><img src="img/s/${pic}.webp" width="264" height="240" alt=""><div><b>${title} <i>${proj}</i></b><small>${sub}</small></div></div>`;
const dot=(c,t)=>`<u><span class="dot" style="background:var(--${c})"></span>${t}</u>`;
const row=(l,bg,c,t,p,d,w)=>`<div class="row" style="--c:var(--${c})"><em style="background:${bg}">${l}</em><div><b>${t}</b><small>${p}&ensp;${d}</small></div><time>${w}</time></div>`;
const others=row('A','#2f6fd6','run','Write the release notes','app','Reading CHANGELOG.md','3m')+row('S','#7a5bd0','ok','Speed up the search page','shop','It now loads in half the time.','now');
const rest=row('W','#c4551f','ok','Fix the page title','website','Every page now shows its own title.','now')+row('A','#2f6fd6','run','Write the release notes','app','Reading CHANGELOG.md','3m');
const safe=t=>t.replace(/[&<>"]/g,c=>`&#${c.charCodeAt()};`);
const tick='<svg viewBox="0 0 12 10" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round"><path d="m1.500 5 3 3 6-6.5"/></svg>';
const told=t=>`<div class="told"><span>${t}</span><span class="sign ok">${tick}</span></div>`;
const box=(hint,text='')=>`<form class="box"><input aria-label="Your message" placeholder="${hint}" value="${text}" maxlength="120" autocomplete="off" enterkeyhint="send"><button aria-label="Send"><svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M8 14V2M3 7l5-5 5 5"/></svg></button></form>`;
const faces={run:'face-1',wait:'face-9',ok:'face-3'},marks={run:'',wait:'!',ok:tick};
const icon=on=>`<svg viewBox="0 0 16 16" aria-hidden="true"><path d="${on?'M3 2h3.5v12H3zM9.5 2H13v12H9.5z':'M4 1.5 14 8 4 14.5z'}"/></svg>`;

/* The prompts for an agent */
all('[data-copy]').forEach(b=>{const t=b.querySelector('b'),was=t.textContent;let back;b.onclick=async()=>{
 const p=$('p-'+b.dataset.copy);
 try{await navigator.clipboard.writeText(p.textContent);t.textContent='Copied, now paste it'}
 catch{p.hidden=false;p.scrollIntoView({block:'center'});getSelection().selectAllChildren(p);t.textContent='Press ⌘C to copy'}
 clearTimeout(back);back=setTimeout(()=>t.textContent=was,2600)
}});

/* A phone can't open a Mac app, so there the button sends the link along */
const touch=/iPhone|iPad|Android/.test(navigator.userAgent)||(navigator.platform==='MacIntel'&&navigator.maxTouchPoints>1);
if(touch)document.querySelector('.go [data-copy]')?.remove();
if(touch)all('[data-get]').forEach(b=>{
 const t=b.querySelector('b'),url=location.hostname.endsWith('.github.io')?location.origin+location.pathname.replace(/[^/]*$/,''):'https://github.com/smit-bugasura/asura-notch';
 t.textContent='Send it to my Mac';b.href=url;
 b.onclick=async e=>{
  e.preventDefault();
  try{await navigator.share({title:'Asura Notch for Mac',url})}catch(x){
   if(x.name==='AbortError')return;
   try{await navigator.clipboard.writeText(url);t.textContent='Link copied, paste it on your Mac'}catch{b.outerHTML=`<p class="fine">On your Mac, open <a href="${url}">${url.replace('https://','')}</a></p>`}
  }
 };
});

/* Lid */
const lid=()=>{const off=$('lid').classList.contains('off');$('lidbtn').textContent=off?'Open the lid':'Close the lid';$('lidout').innerHTML=`<span class="sign run"></span>${off?'Closed, and still working':'Working'}`};
$('lidbtn').onclick=()=>{$('lid').classList.toggle('off');lid()};lid();


/* Past the first screen, the closed notch comes along */
const secs=all('[data-sign]');let was;
const follow=()=>{
 const t=$('story').getBoundingClientRect(),j=[$('calls'),$('row')].filter(Boolean).map(x=>x.getBoundingClientRect());
 $('pill').classList.toggle('on',scrollY>60&&t.bottom<innerHeight*.5&&$('install').getBoundingClientRect().top>innerHeight*.4&&!j.some(r=>r.top<70&&r.bottom>0));
 const s=secs.findLast(x=>x.getBoundingClientRect().top<innerHeight*.5)?.dataset.sign||'run';
 if(s!==was){was=s;$('pface').src=`img/${faces[s]}.webp`;$('psign').className='sign '+s;$('psign').innerHTML=marks[s]}
};
addEventListener('scroll',follow,{passive:true});follow();
