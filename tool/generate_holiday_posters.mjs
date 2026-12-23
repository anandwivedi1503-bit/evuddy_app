// Usage with sharp installed: node tool/generate_holiday_posters.mjs <city-photo>
import { createRequire } from "node:module";
import { mkdir } from "node:fs/promises";
const require = createRequire(import.meta.url);
const sharp = require("sharp");
const photo = process.argv[2];
if (!photo) throw new Error("Pass the EVUDDY city photo path.");
const output = new URL("../assets/holiday/", import.meta.url);
await mkdir(output, { recursive: true });
const star = (x,y,r,c) => `<path d="M${x} ${y-r} Q${x+2} ${y-2} ${x+r} ${y} Q${x+2} ${y+2} ${x} ${y+r} Q${x-2} ${y+2} ${x-r} ${y} Q${x-2} ${y-2} ${x} ${y-r}" fill="${c}"/>`;
function snow(x,y,r) {
  return `<g transform="translate(${x} ${y})" stroke="#ffe1a2" stroke-width="1.5" stroke-linecap="round" opacity=".85">${Array.from({length:6},(_,i)=>`<path transform="rotate(${i*60})" d="M0 0 V-${r} M0 -${r*.6} l-${r*.22} -${r*.22} M0 -${r*.6} l${r*.22} -${r*.22}"/>`).join("")}</g>`;
}
function fir(x,y,angle) {
  return `<g transform="translate(${x} ${y}) rotate(${angle})">
    <path d="M0 0 Q65 48 154 76" stroke="#af9861" stroke-width="4" fill="none"/>
    ${Array.from({length:17},(_,i)=>{
      const a=i*8+5,b=a*.48;
      return `<path d="M${a} ${b} q-9 -18 -23 -32 M${a} ${b} q-5 14 -21 23" stroke="${i%2?"#32946b":"#176343"}" stroke-width="5" stroke-linecap="round" fill="none"/><path d="M${a} ${b} l-14 -22" stroke="#78b48a" stroke-width="1.4"/>`;
    }).join("")}</g>`;
}
function burst(x,y,r,c) {
  return `<g>${Array.from({length:32},(_,i)=>{
    const a=i*Math.PI/16, dx=Math.cos(a),dy=Math.sin(a),n=r*(.76+(i%4)*.08);
    return `<path d="M${x+dx*12} ${y+dy*12} Q${x+dx*n*.65} ${y+dy*n*.65-6} ${x+dx*n} ${y+dy*n}" stroke="${c}" stroke-width="2.5" stroke-linecap="round" fill="none"/><circle cx="${x+dx*(n+6)}" cy="${y+dy*(n+6)}" r="2.5" fill="${c}"/>`;
  }).join("")}</g>`;
}
function overlay(christmas) {
  const decor = christmas
    ? fir(1000,0,140)+fir(960,0,165)+fir(1000,42,125)+
      [760,850,935].map((x,i)=>{
        const y=[66,112,78][i],r=[22,31,25][i];
        return `<path d="M${x} 0 V${y-r}" stroke="#e3bc70" stroke-width="2"/><rect x="${x-7}" y="${y-r-4}" width="14" height="9" rx="3" fill="#e8c57b"/><circle cx="${x}" cy="${y}" r="${r}" fill="url(#bauble)"/><path d="M${x-r*.55} ${y-r*.3} q${r*.45} ${r*.4} ${r*1.1} 0" stroke="#f4cc79" stroke-width="2" fill="none" opacity=".8"/>`;
      }).join("") + snow(695,155,17)+snow(965,205,14)
    : burst(800,98,78,"#ffd78b")+burst(927,168,48,"#f3b9ef")+burst(678,55,38,"#99e9d1");
  const flecks=Array.from({length:48},(_,i)=>{
    const x=(i*137+19)%1000,y=(i*71+13)%330;
    return i%5===0?star(x,y,5+(i%4),"#ffe1a2"):`<circle cx="${x}" cy="${y}" r="${1+i%3}" fill="#ffe1a2" opacity=".65"/>`;
  }).join("");
  return Buffer.from(`<svg xmlns="http://www.w3.org/2000/svg" width="1000" height="650">
    <defs>
      <linearGradient id="fade" x2="0" y2="1"><stop stop-color="${christmas?"#103a2b":"#252047"}"/><stop offset=".25" stop-color="${christmas?"#174b36":"#3a2d62"}" stop-opacity=".93"/><stop offset=".52" stop-color="${christmas?"#17503c":"#3a3064"}" stop-opacity=".38"/><stop offset=".74" stop-color="#162d30" stop-opacity="0"/></linearGradient>
      <radialGradient id="bauble" cx=".28" cy=".22" r=".8"><stop stop-color="#fff0b7"/><stop offset=".18" stop-color="#ef8a58"/><stop offset=".5" stop-color="#b52636"/><stop offset=".85" stop-color="#771a29"/><stop offset="1" stop-color="#e6a653"/></radialGradient>
    </defs>
    <rect width="1000" height="650" fill="url(#fade)"/>${flecks}${decor}
    <rect x="10" y="10" width="980" height="630" rx="30" fill="none" stroke="#efcc88" stroke-opacity=".65" stroke-width="2"/>
  </svg>`);
}
for (const name of ["christmas","newyear"]) {
  const base=await sharp(photo).resize(1000,650,{fit:"cover"}).toBuffer();
  await sharp(base).composite([{input:overlay(name==="christmas")}]).webp({quality:90})
    .toFile(new URL(`${name}.webp`,output).pathname.replace(/^\/(?=[A-Za-z]:)/,""));
}
