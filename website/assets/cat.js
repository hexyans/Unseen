'use strict';

// A 120 by 48 text display. The hidden canvas is only a coverage buffer.
const pre = document.querySelector('.stage pre');
const stage = document.querySelector('.stage');
const cols = 120, rows = 48, sx = 3, sy = 6;
const buffer = document.createElement('canvas');
buffer.width = cols * sx;
buffer.height = rows * sy;
const ctx = buffer.getContext('2d', {willReadFrequently:true});

// The outline comes from AppIcon.svg. The eyes and tail move independently.
const paths = {
  body: new Path2D("M353 692Q328 779 281 848C170 1013 214 1176 370 1176Q392 1176 392 1156Q394 1104 371 1052Q417 1086 418 1159Q418 1176 436 1176H497Q514 1176 514 1159Q516 1086 562 1052Q539 1104 541 1154Q541 1176 563 1176C765 1176 794 966 644 795L614 725Z"),
  fur: new Path2D("M250 370C266 290 323 121 380 121C425 121 499 221 528 307Q582 316 624 335C699 283 805 230 851 245C910 264 873 426 813 542C906 842 427 888 209 689C100 589 116 472 250 370Z"),
  mask: new Path2D("M204 548C204 440 373 318 487 419C551 475 589 451 645 453C731 454 786 543 768 628C745 751 558 760 389 709C289 679 204 627 204 548Z"),
};
const TAU = Math.PI * 2;
const {sin, cos, PI} = Math;
function ease(a,b,t) {
  const u = Math.max(0, Math.min(1, (t-a)/(b-a)));
  return u*u*(3-2*u);
}
const pulse = (t,a,b,c,d) => ease(a,b,t)-ease(c,d,t);

// The tail is built out from the haunch. A slow wave travels along the
// centreline. Each joint inherits its parent's direction and fixed length.
function tail(t) {
  const points = [[639,1106]];
  for (let k=0; k<24; k++) {
    const u=(k+0.5)/24;
    const bend=0.33-2.74*u+0.28*sin(PI*u);
    const sway=(0.17*sin(2*TAU*t-3*u)+0.38*sin(3*TAU*t-4*u))*u;
    const flick = 0.42*pulse(t-0.065*u,0.06,0.135,0.16,0.245);
    const theta=bend+sway+flick*u;
    const [x,y]=points[k];
    points.push([x+30*cos(theta), y+30*sin(theta)]);
  }
  ctx.lineJoin='round';
  ctx.lineCap='round';
  for(let i=1; i<points.length; i++) {
    ctx.lineWidth=94+38*i/24;
    ctx.strokeStyle=i>21 ? '#00f' : '#f00';
    ctx.beginPath();
    ctx.moveTo(...points[i-1]);
    ctx.lineTo(...points[i]);
    ctx.stroke();
  }
}

function pose(t) {
  ctx.resetTransform();
  ctx.clearRect(0,0,buffer.width,buffer.height);
  ctx.translate(buffer.width/2,buffer.height/2);
  ctx.scale(0.465*sx/6,0.465*sy/13);
  ctx.translate(-622,-647);
  tail(t);
  ctx.fillStyle='#f00';
  ctx.fill(paths.body);
  const tilt = -0.305*pulse(t,0.10,0.23,0.74,0.875) + 0.038*sin(TAU*2*t);
  const breath=sin(2*TAU*t);
  ctx.translate(487-13*sin(TAU*t), 661-13*breath+15*pulse(t,0.80,0.855,0.86,0.93));
  ctx.rotate(tilt);
  ctx.translate(-487,-661);
  ctx.fill(paths.fur);
  ctx.fillStyle='#000';
  ctx.fill(paths.mask);
  const look = 30*pulse(t,0.14,0.17,0.46,0.50) - 39*pulse(t,0.50,0.55,0.633,0.683);
  const blink = pulse(t,0.056,0.073,0.079,0.101)+pulse(t,0.56,0.579,0.587,0.61)+pulse(t,0.856,0.872,0.88,0.899);
  ctx.translate(493,565);
  ctx.rotate(14.5*PI/180);
  ctx.fillStyle='#0f0';
  for (let x of [-118,118]) {
    ctx.beginPath();
    ctx.ellipse(x+look,-10*sin(TAU*t),46,89-75*blink,0,0,TAU);
    ctx.fill();
  }
  return ctx.getImageData(0,0,buffer.width,buffer.height).data;
}

function hash(x,y) {
  let i=Math.imul(x+173,123456789)^Math.imul(y+41,362436069);
  i=Math.imul(i^(i>>>16),0x45d9f3b);
  return ((i^(i>>>16))>>>0)/4294967296;
}

// A diagonal sweep erases the tail first. The return wave starts at the eyes.
// Individual glyphs drift up before they fade, following repeatable paths.
const shades='  .:~o+x=*%@$';
const sparks='.+x:*~=';
function raster(t) {
  const pixels=pose(t);
  const cells=new Array(rows*cols).fill(' ');
  const colors=new Uint8Array(cells.length);
  for(let y=0; y<rows; y++)for(let x=0; x<cols; x++) {
    let ink=0,eye=0,tip=0;
    for(let j=0; j<sy; j++){
      let p=((sy*y+j)*buffer.width+x*sx)*4;
      for(let i=0; i<sx; i++,p+=4) {
        ink+=pixels[p]; eye+=pixels[p+1]; tip+=pixels[p+2];
      }
    }
    const intensity=(ink+eye+tip)/(sx*sy*255);
    if(intensity<0.10)continue;
    const seed=hash(x,y), pos=y*cols+x;
    let coverage=intensity;
    if(eye<ink+tip){
      const arrival=0.24+0.20*(1-(x/cols*0.51+y/rows*0.49))+0.024*sin(x*0.19+y*0.28)+0.053*(seed-0.5);
      const distance=Math.hypot((x-49)*0.55,y-21)/36;
      const restore=0.633+0.212*distance+0.061*(seed-0.5);
      const age=Math.min(t-arrival,restore-t);
      if(age>0) {
        const u=age/(0.033+0.091*hash(x+22,y));
        if(u>=1 || seed<0.59)continue;
        const dx=Math.round(u*(2+10*hash(x,y+39))*sin(1.9*u+x*0.2+y*0.085));
        const dy=Math.round(u*(3+6*hash(x+71,y)));
        const drift=(y-dy)*cols+x+dx;
        if(x+dx<0||x+dx>=cols||y<dy||cells[drift]!==' ')continue;
        cells[drift]=u>0.65 ? '.' : sparks[Math.floor(seed*83)%sparks.length];
        colors[drift]=(seed>0.945&&u<0.7) ? 1 : 2;
        continue;
      }
      coverage*=1-ease(-0.039,0.006,age);
    }
    const rank=Math.min(shades.length-1,Math.round(coverage*12));
    if(rank<2)continue;
    cells[pos]=shades[rank];
    colors[pos]=(eye+tip>ink)?1:0;
  }
  let result='';
  for(let y=0; y<rows; y++){
    let prev=0, line='';
    for(let x=0; x<cols; x++){
      const j=y*cols+x, color=colors[j];
      if(color!==prev){
        if(prev) line+='</span>';
        if(color) line+=color===1?'<span class="m">':'<span class="s">';
        prev=color;
      }
      line+=cells[j];
    }
    result+=line.trimEnd()+(prev?'</span>':'')+'\n';
  }
  return result;
}

// Calculate each of the original 160 poses once, as it first comes on screen.
// The markup contains only the fixed glyph palettes and two colour spans.
const frames = new Array(160);
const motion = document.querySelector('#motion');
const videoDialog = document.querySelector('#film');
const reduced = matchMedia('(prefers-reduced-motion: reduce)');
let paused = reduced.matches;
let frame = 0;
let startTime;
let request;

function paint(index) {
  frame = index;
  frames[index] ??= raster(index / frames.length);
  pre.innerHTML = frames[index];
}

function tick(time) {
  startTime ??= time - frame * 40;
  const next = Math.floor((time - startTime) / 40) % frames.length;
  if (next !== frame) paint(next);
  request = requestAnimationFrame(tick);
}

function syncPlayback() {
  cancelAnimationFrame(request);
  startTime = undefined;
  motion.classList.toggle('paused', paused);
  motion.setAttribute('aria-label', paused ? '播放动画' : '暂停动画');
  if (!paused && !document.hidden && !videoDialog.open) request = requestAnimationFrame(tick);
}

motion.addEventListener('click', () => {
  paused = !paused;
  syncPlayback();
});
reduced.addEventListener('change', () => {
  paused = reduced.matches;
  paint(0);
  syncPlayback();
});
document.addEventListener('visibilitychange', syncPlayback);
new MutationObserver(syncPlayback).observe(videoDialog, { attributes: true, attributeFilter: ['open'] });

// Very narrow windows and phones in landscape can be smaller than a preset.
function fit() {
  const max = Math.min(stage.clientWidth / 614, stage.clientHeight / 590);
  pre.style.setProperty('--fit', max);
}
fit();
new ResizeObserver(fit).observe(stage);
paint(0);
motion.hidden = false;
syncPlayback();
