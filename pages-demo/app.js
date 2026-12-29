"use strict";
const by=id=>document.getElementById(id), elem=(tag,cls,txt)=>{const e=document.createElement(tag);if(cls)e.className=cls;if(txt!==undefined)e.textContent=txt;return e;};
const val=x=>x==="-"?"Absent":x===""?"Present empty":"Hex "+x;
function fields(op){return op.split(",")}
function render(c){
  const status=by("status");status.className=c.status;status.textContent=c.status.toUpperCase()+" · "+c.expanded+" search nodes";
  by("operations").replaceChildren();for(const raw of c.operations){let [id,client,kind,key,value,start,end]=fields(raw),row=elem("div","op");row.dataset.id=id;row.append(elem("strong","",("ID "+id+" · "+(kind==="r"?"READ":"WRITE"))),elem("span","",val(value)),elem("small","","key "+key+" · client "+client+" · "+start+"–"+end));by("operations").append(row);}
  by("witness").textContent=c.witness.length?c.witness.join(" → ")+" · independently replayed":"No witness";
  by("detail").textContent=c.status==="unknown"?"Search limit was reached; this is not an impossible-history finding.":c.status==="impossible"?"No valid ordering exists for this finite fixture under the diagnostic rules.":"Original operation IDs form a complete witness verified by native detached replay.";
}
function select(d){let cases=by("study").value==="matrix"?d.cases:d.budget_cases;by("case").replaceChildren();
  cases.forEach((c,i)=>{let values=c.operations.map(o=>val(fields(o)[4])).join(" / ");let o=elem("option","",by("study").value==="matrix"?(i+1)+": "+values:"Budget "+c.budget);o.value=String(i);by("case").append(o)});
  by("case").onchange=()=>render(cases[Number(by("case").value)]);render(cases[0]);}
fetch("capture.json").then(r=>{if(!r.ok)throw Error();return r.json()}).then(d=>{
  if(d.schema!=="tessera-recorded-history-v1"||d.cases.length!==27||d.budget_cases.length!==2)throw Error();
  by("source").textContent="Native source "+d.source.slice(0,12)+" · 27 literal-order fixtures and two budget states";
  by("study").onchange=()=>select(d);select(d);
}).catch(()=>{by("source").textContent="Native output unavailable. Refresh to retry.";by("study").disabled=true;by("case").disabled=true;});
