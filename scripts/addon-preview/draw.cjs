// Paints what frames.lua wrote (out/<scene>.json) as pictures:
//
//   NODE_PATH=$(npm root -g) node draw.cjs out/today.json [more.json] [--scale 2]
//
// One picture a scene, beside its json.
const fs = require('fs');
const path = require('path');
const { chromium } = require('playwright');

const args = process.argv.slice(2);
const at = args.indexOf('--scale');
const SCALE = at >= 0 ? Number(args.splice(at, 2)[1]) : 1.6;
const HERE = __dirname;
const MEDIA = path.join(HERE, '..', '..', 'addon', 'AzerothCapital', 'Media');

// A TGA of ours (32 bits, plain or run-length) as a data the page reads.
function tga(file) {
  const b = fs.readFileSync(file);
  const id = b[0], type = b[2], w = b.readUInt16LE(12), h = b.readUInt16LE(14), bpp = b[16] / 8, top = b[17] & 0x20;
  const out = Buffer.alloc(w * h * 4);
  let p = 18 + id, i = 0;
  const put = (o) => {
    const x = i % w, y = Math.floor(i / w), yy = top ? y : h - 1 - y, q = (yy * w + x) * 4;
    out[q] = b[o + 2]; out[q + 1] = b[o + 1]; out[q + 2] = b[o]; out[q + 3] = bpp === 4 ? b[o + 3] : 255;
    i++;
  };
  while (i < w * h) {
    if (type === 10) {
      const c = b[p++], n = (c & 127) + 1;
      if (c & 128) { for (let k = 0; k < n; k++) put(p); p += bpp; } else for (let k = 0; k < n; k++) { put(p); p += bpp; }
    } else { put(p); p += bpp; }
  }
  return { w, h, d: out.toString('base64') };
}

const media = {};
const walk = (dir, base) => {
  for (const f of fs.readdirSync(dir, { withFileTypes: true })) {
    if (f.isDirectory()) walk(path.join(dir, f.name), base + f.name + '/');
    else if (/\.tga$/i.test(f.name)) media[(base + f.name).replace(/\.tga$/i, '').toLowerCase()] = tga(path.join(dir, f.name));
  }
};
walk(MEDIA, '');

const page = (scenes, fonts) => `<!doctype html><meta charset=utf-8><style>${fonts.map((k) => `@font-face{font-family:"${k}";src:url("file://${path.join(HERE, 'out', k + '.ttf')}")}`).join('')}
body{margin:0;background:#33402f}canvas{display:block}</style><script>
const MEDIA=${JSON.stringify(media)};
const SCALE=${SCALE};
const pics={};
for(const k in MEDIA){const m=MEDIA[k];const c=document.createElement('canvas');c.width=m.w;c.height=m.h;const x=c.getContext('2d');const im=x.createImageData(m.w,m.h);const s=atob(m.d);for(let i=0;i<s.length;i++)im.data[i]=s.charCodeAt(i);x.putImageData(im,0,0);pics[k]=c;}
const css=(c,a)=>'rgba('+c.slice(0,3).map(v=>Math.round(Math.max(0,Math.min(1,v))*255)).join(',')+','+((c[3]==null?1:c[3])*(a==null?1:a))+')';
function tinted(pic,v,key){const k=key+'|'+(v||[1,1,1]).slice(0,3).map(x=>Math.round(x*255)).join(',');if(tinted.c[k])return tinted.c[k];const c=document.createElement('canvas');c.width=pic.width;c.height=pic.height;const x=c.getContext('2d');x.drawImage(pic,0,0);
 const d=x.getImageData(0,0,c.width,c.height);const q=v||[1,1,1];for(let i=0;i<d.data.length;i+=4){d.data[i]*=Math.min(1,q[0]);d.data[i+1]*=Math.min(1,q[1]);d.data[i+2]*=Math.min(1,q[2]);}x.putImageData(d,0,0);return tinted.c[k]=c;}
tinted.c={};
function hash(s){let h=7;for(const c of s)h=(h*31+c.charCodeAt(0))>>>0;return h;}
function icon(x,key,r,crop){const h=hash(key);const hue=h%360;x.save();x.beginPath();x.rect(...r);x.clip();
 const g=x.createLinearGradient(r[0],r[1],r[0]+r[2],r[1]+r[3]);g.addColorStop(0,'hsl('+hue+',38%,42%)');g.addColorStop(1,'hsl('+((hue+40)%360)+',45%,16%)');x.fillStyle=g;x.fillRect(...r);
 x.fillStyle='hsla('+((hue+180)%360)+',45%,72%,.85)';const cx=r[0]+r[2]/2,cy=r[1]+r[3]/2,u=r[2]/2;x.beginPath();
 const kind=(h>>8)%4;if(kind===0){x.ellipse(cx,cy+u*.12,u*.42,u*.5,0,0,7);x.rect(cx-u*.16,cy-u*.7,u*.32,u*.4);}else if(kind===1){x.moveTo(cx,cy-u*.7);x.quadraticCurveTo(cx+u*.8,cy,cx,cy+u*.7);x.quadraticCurveTo(cx-u*.8,cy,cx,cy-u*.7);}else if(kind===2){x.moveTo(cx-u*.6,cy+u*.4);x.lineTo(cx-u*.3,cy-u*.35);x.lineTo(cx+u*.3,cy-u*.35);x.lineTo(cx+u*.6,cy+u*.4);x.closePath();}else{x.moveTo(cx,cy-u*.65);x.lineTo(cx+u*.55,cy-u*.1);x.lineTo(cx,cy+u*.7);x.lineTo(cx-u*.55,cy-u*.1);x.closePath();}x.fill();
 if(!crop){x.strokeStyle='rgba(190,190,190,.7)';x.lineWidth=r[2]*.06;x.strokeRect(r[0]+r[2]*.03,r[1]+r[3]*.03,r[2]*.94,r[3]*.94);}
 x.restore();}
function slice(x,pic,r,m,s){const [l,t,ri,b]=m;const W=pic.width,H=pic.height;let k=s;const maxW=r[2]/(l+ri),maxH=r[3]/(t+b);k=Math.min(k,maxW,maxH);
 const xs=[0,l,W-ri,W],ys=[0,t,H-b,H];const xd=[r[0],r[0]+l*k,r[0]+r[2]-ri*k,r[0]+r[2]],yd=[r[1],r[1]+t*k,r[1]+r[3]-b*k,r[1]+r[3]];
 for(let i=0;i<3;i++)for(let j=0;j<3;j++){const sw=xs[i+1]-xs[i],sh=ys[j+1]-ys[j],dw=xd[i+1]-xd[i],dh=yd[j+1]-yd[j];if(sw>0&&sh>0&&dw>0&&dh>0){
  // (the stretched middles from their inner texels, so no seam is made up here)
  const ix=i===1?Math.min(.49,sw/2):0,iy=j===1?Math.min(.49,sh/2):0;x.drawImage(pic,xs[i]+ix,ys[j]+iy,sw-2*ix,sh-2*iy,xd[i],yd[j],dw,dh);}}}
function rr(x,r,q){x.beginPath();x.roundRect(r[0],r[1],r[2],r[3],q);}
function art(x,name,r,s){const n=name.slice(5);
 if(n.startsWith('red-button')){const g=x.createLinearGradient(0,r[1],0,r[1]+r[3]);g.addColorStop(0,'#8e1b12');g.addColorStop(.5,'#6d0f0a');g.addColorStop(1,'#4a0806');x.fillStyle=g;x.fillRect(...r);x.strokeStyle='#a88b4a';x.lineWidth=s;x.beginPath();x.moveTo(r[0],r[1]+.5*s);x.lineTo(r[0]+r[2],r[1]+.5*s);x.moveTo(r[0],r[1]+r[3]-.5*s);x.lineTo(r[0]+r[2],r[1]+r[3]-.5*s);if(n.endsWith('left')){x.moveTo(r[0]+.5*s,r[1]);x.lineTo(r[0]+.5*s,r[1]+r[3]);}if(n.endsWith('right')){x.moveTo(r[0]+r[2]-.5*s,r[1]);x.lineTo(r[0]+r[2]-.5*s,r[1]+r[3]);}x.stroke();return;}
 if(n==='close'){const q=[r[0]+r[2]*.2,r[1]+r[3]*.2,r[2]*.6,r[3]*.6];x.fillStyle='#7a140d';rr(x,q,2*s);x.fill();x.strokeStyle='#c7a95a';x.lineWidth=s;x.stroke();x.strokeStyle='#ffd45e';x.lineWidth=1.8*s;x.beginPath();x.moveTo(q[0]+q[2]*.28,q[1]+q[3]*.28);x.lineTo(q[0]+q[2]*.72,q[1]+q[3]*.72);x.moveTo(q[0]+q[2]*.72,q[1]+q[3]*.28);x.lineTo(q[0]+q[2]*.28,q[1]+q[3]*.72);x.stroke();return;}
 if(n==='check'){const q=[r[0]+r[2]*.2,r[1]+r[3]*.2,r[2]*.6,r[3]*.6];x.fillStyle='#15120e';rr(x,q,2*s);x.fill();x.strokeStyle='#8c7a52';x.lineWidth=1.2*s;x.stroke();return;}
 if(n==='checked'){x.strokeStyle='#ffd100';x.lineWidth=2.4*s;x.beginPath();x.moveTo(r[0]+r[2]*.3,r[1]+r[3]*.5);x.lineTo(r[0]+r[2]*.46,r[1]+r[3]*.68);x.lineTo(r[0]+r[2]*.76,r[1]+r[3]*.28);x.stroke();return;}
 if(n==='input'){x.fillStyle='rgba(0,0,0,.6)';rr(x,r,3*s);x.fill();x.strokeStyle='rgba(180,180,180,.5)';x.lineWidth=s;x.stroke();return;}
 if(n==='window'){x.fillStyle='rgba(20,20,22,.95)';x.fillRect(...r);x.strokeStyle='#8a8a8a';x.lineWidth=2*s;x.strokeRect(...r);x.fillStyle='#3a1210';x.fillRect(r[0]+2*s,r[1]+2*s,r[2]-4*s,20*s);return;}
 if(n==='scrollbar'){x.fillStyle='rgba(0,0,0,.45)';x.fillRect(...r);x.fillStyle='#7b7461';rr(x,[r[0]+2*s,r[1]+8*s,r[2]-4*s,40*s],3*s);x.fill();return;}
}
function text(x,o,r,s,H){const size=o.size*s;x.font=size+'px "'+o.key+'"';x.fontKerning='none';x.textBaseline='alphabetic';const lh=(o.size+(o.sp||0))*s;const total=o.lines.length*size+(o.lines.length-1)*(o.sp||0)*s;
 let y=o.jv==='TOP'?r[1]:o.jv==='BOTTOM'?r[1]+r[3]-total:r[1]+(r[3]-total)/2;
 for(const line of o.lines){let w=0;for(const q of line)w+=q.icon!=null?(q.w>0?q.w*s:size):x.measureText(q.text).width;let cx=o.jh==='LEFT'?r[0]:o.jh==='RIGHT'?r[0]+r[2]-w:r[0]+(r[2]-w)/2;const base=y+size*.86;
  for(const q of line){if(q.icon!=null){const h=q.h>0?q.h*s:size,ww=q.w>0?q.w*s:size;paint(x,{k:'tex',tex:q.icon,coord:null},[cx,y+(size-h)/2,ww,h],s);cx+=ww;continue;}
   const col=q.color?q.color:css(o.c);
   if(o.shadow&&o.shadow[3]!==0&&(o.sx||o.sy)){x.fillStyle=css(o.shadow);x.fillText(q.text,cx+o.sx*s,base-o.sy*s);}
   if((o.flags||'').includes('OUTLINE')){x.strokeStyle='#000';x.lineWidth=2*s;x.lineJoin='round';x.strokeText(q.text,cx,base);}
   x.fillStyle=col;x.fillText(q.text,cx,base);cx+=x.measureText(q.text).width;}
  y+=lh;}}
function paint(x,o,r,s){
 if(o.solid){let c=o.solid;if(o.v)c=[c[0]*o.v[0],c[1]*o.v[1],c[2]*o.v[2],c[3]*(o.v[3]??1)];x.fillStyle=css(c);x.fillRect(...r);return;}
 const t=(o.tex||'').replace(/\\\\/g,'/');const low=t.toLowerCase();const v=o.v||[1,1,1,1];
 if(/white8x8$|chatframebackground$/.test(low)){if(o.gradient){const g=o.gradient[0]==='VERTICAL'?x.createLinearGradient(0,r[1]+r[3],0,r[1]):x.createLinearGradient(r[0],0,r[0]+r[2],0);g.addColorStop(0,css(o.gradient[1]));g.addColorStop(1,css(o.gradient[2]));x.fillStyle=g;}else x.fillStyle=css(v);x.fillRect(...r);return;}
 const own=low.match(/addons\\/azerothcapital\\/media\\/(.+?)(\\.tga)?$/);
 if(own&&pics[own[1]]){x.save();x.globalAlpha*=(v[3]??1);let pic=tinted(pics[own[1]],v,own[1]);
  if(o.gradient){const c=document.createElement('canvas');c.width=Math.ceil(r[2]);c.height=Math.ceil(r[3]);const q=c.getContext('2d');if(o.slice)slice(q,tinted(pics[own[1]],[1,1,1],own[1]),[0,0,c.width,c.height],o.slice,s);else q.drawImage(pics[own[1]],0,0,c.width,c.height);q.globalCompositeOperation='source-in';const g=o.gradient[0]==='VERTICAL'?q.createLinearGradient(0,c.height,0,0):q.createLinearGradient(0,0,c.width,0);g.addColorStop(0,css(o.gradient[1]));g.addColorStop(1,css(o.gradient[2]));q.fillStyle=g;q.fillRect(0,0,c.width,c.height);x.drawImage(c,r[0],r[1],r[2],r[3]);}
  else if(o.slice)slice(x,pic,r,o.slice,s);
  else if(o.coord&&o.coord.length===4)x.drawImage(pic,o.coord[0]*pic.width,o.coord[2]*pic.height,(o.coord[1]-o.coord[0])*pic.width,(o.coord[3]-o.coord[2])*pic.height,...r);
  else x.drawImage(pic,...r);x.restore();return;}
 if(low.startsWith('game:')){art(x,low,r,s);return;}
 if(low.startsWith('icon:')||/^\\d+$/.test(low)||low.includes('interface/icons')){icon(x,low,r,!!o.coord);return;}
 if(low.includes('readycheck-ready')){x.strokeStyle='#38d14a';x.lineWidth=r[2]*.16;x.lineCap='round';x.beginPath();x.moveTo(r[0]+r[2]*.2,r[1]+r[3]*.55);x.lineTo(r[0]+r[2]*.42,r[1]+r[3]*.78);x.lineTo(r[0]+r[2]*.82,r[1]+r[3]*.22);x.stroke();return;}
 const coin=low.match(/moneyframe\\/ui-(gold|silver|copper)icon/);
 if(coin){const tone={gold:['#ffe28a','#c8911c'],silver:['#f2f4f7','#8d949e'],copper:['#e9a477','#8f4a22']}[coin[1]];const d=Math.min(r[2],r[3])*.36,cx=r[0]+r[2]*.5,cy=r[1]+r[3]*.54;const g=x.createLinearGradient(0,cy-d,0,cy+d);g.addColorStop(0,tone[0]);g.addColorStop(1,tone[1]);x.fillStyle=g;x.beginPath();x.arc(cx,cy,d,0,7);x.fill();return;}
 if(low.includes('readycheck-waiting')){x.fillStyle='#e8c22a';x.font='bold '+r[3]*.9+'px game';x.fillText('?',r[0]+r[2]*.28,r[1]+r[3]*.82);return;}
 if(low.includes('sizegrabber')){x.strokeStyle='rgba(200,190,160,.6)';x.lineWidth=s;for(let i=1;i<4;i++){x.beginPath();x.moveTo(r[0]+r[2],r[1]+r[3]*i/4);x.lineTo(r[0]+r[2]*i/4,r[1]+r[3]);x.stroke();}return;}
 if(low.includes('statusbar')){const g=x.createLinearGradient(0,r[1],0,r[1]+r[3]);g.addColorStop(0,css([v[0]*.7,v[1]*.7,v[2]*.7,v[3]]));g.addColorStop(.4,css(v));g.addColorStop(1,css([v[0]*.5,v[1]*.5,v[2]*.5,v[3]]));x.fillStyle=g;x.fillRect(...r);return;}
 missing.add(t);x.fillStyle='rgba(255,0,255,.35)';x.fillRect(...r);
}
const missing=new Set();
function backdrop(x,o,r,s){const b=o.b;const low=b.bg.replace(/\\\\/g,'/').toLowerCase();const q=b.inset*s;const inner=[r[0]+q,r[1]+q,r[2]-2*q,r[3]-2*q];
 if(b.bg){if(low.includes('dialogbox-background')){x.fillStyle='rgba(18,18,22,.55)';x.fillRect(...inner);}else{x.fillStyle=css(o.bg);x.fillRect(...inner);}}
 const e=b.edge.replace(/\\\\/g,'/').toLowerCase();if(!e)return;const w=b.size*s;
 if(e.includes('white8x8')){x.fillStyle=css(o.ec);x.fillRect(r[0],r[1],r[2],w);x.fillRect(r[0],r[1]+r[3]-w,r[2],w);x.fillRect(r[0],r[1]+w,w,r[3]-2*w);x.fillRect(r[0]+r[2]-w,r[1]+w,w,r[3]-2*w);}
 else{const f=w*.22;x.strokeStyle=css(o.ec);x.lineWidth=f;rr(x,[r[0]+f,r[1]+f,r[2]-2*f,r[3]-2*f],w*.3);x.stroke();}}
window.draw=function(scene){const V=scene.view;const c=document.createElement('canvas');c.width=Math.round(V[2]*SCALE);c.height=Math.round(V[3]*SCALE);const x=c.getContext('2d');document.body.appendChild(c);
 const g=x.createLinearGradient(0,0,c.width,c.height);g.addColorStop(0,'#5d7348');g.addColorStop(.5,'#46603f');g.addColorStop(1,'#2f3f3a');x.fillStyle=g;x.fillRect(0,0,c.width,c.height);
 const R=r=>[(r[0]-V[0])*SCALE,(V[1]+V[3]-r[1]-r[3])*SCALE,r[2]*SCALE,r[3]*SCALE];
 for(const o of scene.ops){x.save();x.globalAlpha=o.alpha??1;if(o.clip){const k=R(o.clip);x.beginPath();x.rect(...k);x.clip();}
  const s=o.s*SCALE;
  if(o.k==='line'){const a=R([o.x1,o.y1,0,0]),b=R([o.x2,o.y2,0,0]);x.strokeStyle=css(o.v||[1,1,1,1]);x.lineWidth=o.t*SCALE;x.beginPath();x.moveTo(a[0],a[1]);x.lineTo(b[0],b[1]);x.stroke();}
  else{const r=R(o.r);if(o.k==='backdrop')backdrop(x,o,r,s);else if(o.k==='text')text(x,o,r,s);else if(o.k==='tex'){if(o.round){rr(x,r,r[2]*o.round);x.clip();}paint(x,o,r,s);}}
  x.restore();}
 return [...missing];};
</script>`;

(async () => {
  const fonts = fs.readdirSync(path.join(HERE, 'out')).filter((f) => f.endsWith('.ttf')).map((f) => f.slice(0, -4));
  const browser = await chromium.launch();
  const p = await browser.newPage({ viewport: { width: 1600, height: 1000 } });
  p.on('pageerror', (e) => console.error('page:', e.message));
  const html = path.join(HERE, 'out', 'page.html');
  fs.writeFileSync(html, page([], fonts));
  await p.goto('file://' + html);
  await p.evaluate((f) => Promise.all(f.map((k) => document.fonts.load('12px "' + k + '"', 'Aa1'))), fonts);
  for (const file of args) {
    const scene = JSON.parse(fs.readFileSync(file, 'utf8'));
    const missing = await p.evaluate((s) => { document.querySelectorAll('canvas').forEach((c) => c.remove()); return window.draw(s); }, scene);
    const data = await p.evaluate(() => document.querySelector('canvas').toDataURL('image/png'));
    const out = file.replace(/\.json$/, '.png');
    fs.writeFileSync(out, Buffer.from(data.split(',')[1], 'base64'));
    console.log(out, missing.length ? 'no picture for: ' + missing.join(', ') : '');
  }
  await browser.close();
})();
