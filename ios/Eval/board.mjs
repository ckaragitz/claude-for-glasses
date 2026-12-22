// Live-board check: two made-up meetings, heard in pieces, one board model each; graded blind by Opus.
import {spawn} from 'node:child_process'; import fs from 'node:fs'; import os from 'node:os';
const src=fs.readFileSync(import.meta.dirname + '/../ClaudeKit/Sources/ClaudeKit/Assistant.swift','utf8');
const sys=src.match(/assistantPrompt = """\n([\s\S]*?)\n {2}"""/)[1].replace(/^ {2}/gm,'');
const str=d=>({type:'array',items:{type:'string'},description:d}); const T={type:'string'};
const obj=p=>({type:'object',properties:p,required:Object.keys(p).sort(),additionalProperties:false});
const schema=obj({title:{...T,description:'A name for this session, up to 5 words.'},now:{...T,description:"What's being discussed right now, up to 10 words."},points:str('Key points so far.'),decisions:str('What was settled.'),todos:{type:'array',items:obj({text:T,owner:T})},people:{type:'array',items:obj({name:T,about:T})},suggestion:{...T,description:'Something worth saying next, up to 20 words, or empty.'}});
const meetings=[
 {ctx:'It is Monday, October 5. The wearer is Alex, who runs product.',parts:[
  "okay thanks everyone for joining so uh this is about the fall launch i'm priya i'm running the launch side\nand sam from q a here hi",
  "so the beta is done feature wise we closed the last of it on friday\nyeah but testing wise i need two more weeks honestly the pairing flow still drops one in ten",
  "two weeks puts us at the nineteenth\nor we ship the fourteenth and pull pairing into a point release\nhmm i'd rather not pull it",
  "what if sam gets lena from the android team for a week\nif i get lena then i can do it by the thirteenth\nokay then let's say october fourteenth final\nfourteenth works for me",
  "[to you] note that lena is only free until friday\nwho's doing the venue\ni'll book it by wednesday that's priya\nand i'll get you the pricing sheet by friday alex here",
  "what about sign off on pricing\ngood question i assumed finance\nno one's talked to them",
  "last thing the press note let's drop it we don't have budget\nagreed no press note"],
  must:'Ship date Oct 14 decided (not 19, not undecided). Pairing stays in (not pulled). No press note decided. Priya books venue by Wednesday. The wearer (me/Alex) sends pricing sheet by Friday. Sam gets Lena for a week / Lena free until Friday. Open: who signs off on pricing, finance not contacted. No invented facts or speakers.'},
 {ctx:'The wearer is Alex, planning a kitchen repair with a contractor.',parts:[
  "so i took a look and the leak is behind the dishwasher the supply line's corroded\nis that expensive\nline itself no maybe one eighty with labor",
  "but the floor under it is soft so there's some rot about four square feet\nokay what does that cost",
  "ballpark twelve hundred if the subfloor's all we replace more if the joist is gone\nand when would you know\nonce i pull the dishwasher so thursday morning",
  "could you do thursday at eight\nyes eight works\nokay let's do the line for sure and hold on the floor until you've seen the joist",
  "you'll want to shut the water off tonight\nok where's the valve\nunder the sink on the left\nand i'll send you a written quote tomorrow",
  "do you take checks\nyep or card with three percent"],
  must:'Leak: corroded supply line behind dishwasher, ~$180. Rot ~4 sq ft, ~$1,200, more if joist is bad. Decided: fix the line; wait on the floor until joist seen. Thursday 8am. To-dos: wearer shuts off water tonight (valve under sink on left); contractor sends written quote tomorrow. No invented facts/names.'}];
// node board.mjs [model:effort …]
const variants=(process.argv.length>2?process.argv.slice(2):['claude-sonnet-5-6:low']).map(v=>v.split(':'));
const home=fs.mkdtempSync(os.tmpdir()+'/b-');
const claude=(model,effort,system,text,sch)=>new Promise((res,rej)=>{const p=spawn('claude',['-p','--strict-mcp-config','--setting-sources','','--disable-slash-commands','--no-session-persistence','--output-format','json','--model',model,'--effort',effort,'--system-prompt',system,'--tools','','--json-schema',JSON.stringify(sch)],{cwd:home});let o='';p.stdout.on('data',d=>o+=d);p.on('close',()=>{try{const j=JSON.parse(o);const r=Array.isArray(j)?j.findLast(e=>e.type==='result'):j;res(r)}catch(e){rej(o.slice(0,300))}});p.stdin.end(text)});
const gs=obj({why:T,missing:str('Facts from the reference that are missing or wrong on the board'),invented:str('Claims not supported by the transcript'),score:{type:'integer',description:'0-10: how well the final board serves someone glancing at it'}});
const price={'claude-haiku-5-5':[.1,.5,.01],'claude-sonnet-5-6':[2,10,.1]};
const jobs=[];for(const v of variants)for(let m=0;m<2;m++)for(let r=0;r<3;r++)jobs.push([v,m,r]);
const out=[];await Promise.all([...Array(9)].map(async()=>{for(let j;j=jobs.shift();){const [[model,eff],m,r]=j,M=meetings[m];let board={title:'',points:[],decisions:[],todos:[],people:[],suggestion:''},prev='',cost=0,sug=0,ms=0;
 for(const p of M.parts){const x=await claude(model,eff,sys,`<context>\n${M.ctx}\n</context>\n<board>${JSON.stringify(board)}</board>\n<earlier>${prev}</earlier>\n<new>${p}</new>\nUpdate the board with what's new.`,schema);if(!x.structured_output){console.log('none',model,x.result?.slice(0,100));continue}board=x.structured_output;prev=p;ms+=x.duration_api_ms;if(board.suggestion)sug++;const u=x.modelUsage[model],[i,o,c]=price[model];cost+=(u.inputTokens*i+u.cacheCreationInputTokens*i*1.25+u.cacheReadInputTokens*c+u.outputTokens*o)/1e6}
 const g=(await claude('claude-opus-5-6','low','You grade a live meeting board kept by an assistant. Judge the board only.',`<transcript>${M.parts.join('\n')}</transcript>\n<reference>${M.must}</reference>\n<board>${JSON.stringify(board)}</board>`,gs)).structured_output;
 out.push({v:model+' '+eff,m,score:g.score,missing:g.missing,invented:g.invented,why:g.why,cost,sug:sug/M.parts.length,points:board.points.length,ms:ms/M.parts.length,board})}}));
fs.mkdirSync(import.meta.dirname+'/results',{recursive:true});fs.writeFileSync(import.meta.dirname+'/results/board.json',JSON.stringify(out,null,1));
const by=Object.groupBy(out,o=>o.v);const mean=a=>a.reduce((x,y)=>x+y,0)/a.length;
for(const [k,a] of Object.entries(by))console.log(k,'score',mean(a.map(x=>x.score)).toFixed(1),a.map(x=>x.score).join(','),'missing',mean(a.map(x=>x.missing.length)).toFixed(1),'invented',mean(a.map(x=>x.invented.length)).toFixed(1),'suggest',mean(a.map(x=>x.sug)).toFixed(2),'pts',mean(a.map(x=>x.points)).toFixed(0),'¢/meeting',(100*mean(a.map(x=>x.cost))).toFixed(2),'s',(mean(a.map(x=>x.ms))/1000).toFixed(1));
for(const o of out)console.log(o.m,o.score,JSON.stringify(o.missing).slice(0,200),JSON.stringify(o.invented).slice(0,200),'SUG',o.board.suggestion);
