import assert from "node:assert/strict";import fs from "node:fs";import {chromium} from "playwright";
const d=JSON.parse(fs.readFileSync(process.argv[2],"utf8")),url=process.argv[3], val=x=>x==="-"?"Absent":x===""?"Present empty":"Hex "+x;
const browser=await chromium.launch({headless:true});try{for(const viewport of [{width:1280,height:720},{width:375,height:812}]){
 const p=await browser.newPage({viewport});let errors=[];p.on("pageerror",e=>errors.push(String(e)));await p.goto(url);await p.locator("#case option").first().waitFor({state:"attached"});
 for(const [mode,cases] of [["matrix",d.cases],["budget",d.budget_cases]]){
  await p.locator("#study").selectOption(mode);assert.equal(await p.locator("#case option").count(),cases.length);
  for(const [i,c] of cases.entries()){await p.locator("#case").selectOption(String(i));
   assert.equal(await p.locator("#status").textContent(),c.status.toUpperCase()+" · "+c.expanded+" search nodes");
   assert.equal(await p.locator("#witness").textContent(),c.witness.length?c.witness.join(" → ")+" · independently replayed":"No witness");
   assert.deepEqual(await p.locator("#operations .op").evaluateAll(es=>es.map(e=>[e.dataset.id,e.querySelector("strong").textContent,e.querySelector("span").textContent,e.querySelector("small").textContent])),c.operations.map(o=>{let [id,client,kind,key,value,start,end]=o.split(",");return [id,"ID "+id+" · "+(kind==="r"?"READ":"WRITE"),val(value),"key "+key+" · client "+client+" · "+start+"–"+end]}));
   assert.equal(await p.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),true);
  }
 }assert.deepEqual(errors,[]);await p.close();
}}finally{await browser.close()}
console.log("Tessera native recorder: 58 viewport/case checks, absent/empty and search budget verified");
