const t=(n,f)=>{ let b=1e9; for(let i=0;i<5;i++){ const s=performance.now(); f(); b=Math.min(b,performance.now()-s);} console.log(n.padEnd(14),b.toFixed(1),'ms'); };
const N=1e6, src=Float64Array.from({length:N},(_,i)=>(i*7919)%N);
t('push 1e6',()=>{const a=[];for(let i=0;i<N;i++)a.push(i);});
t('sort 1e6',()=>{Array.from(src).sort((a,b)=>a-b);});
t('map+filter',()=>{Array.from(src).map(x=>x*2).filter(x=>x&2).reduce((a,b)=>a+b,0);});
t('splice 2e4',()=>{const a=Array.from({length:1e5},(_,i)=>i);for(let i=0;i<2e4;i++)a.splice((i*31)%a.length,1);});
t('unshift 2e4',()=>{const a=[];for(let i=0;i<2e4;i++)a.unshift(i);});
t('concat',()=>{let a=[];for(let i=0;i<300;i++)a=a.concat(Array.from({length:1000},(_,k)=>k));});
t('objects 1e6',()=>{const a=[];for(let i=0;i<N;i++)a.push({x:i,y:i});});
