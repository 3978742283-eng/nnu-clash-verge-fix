'use strict';
const fs = require('node:fs'), vm = require('node:vm'), path=require('node:path'), assert=require('node:assert/strict');
const {execFileSync}=require('node:child_process');
const base=__dirname;
const site=JSON.parse(fs.readFileSync(path.join(base,'catalog.json'),'utf8'));
// Test the output of the installer, including the real list. No second PAC implementation.
const cmd=String.raw`$ErrorActionPreference='Stop';. .\src\Campus.ps1;[Console]::Write((New-CampusPac (Join-Path $PWD 'Campus.txt')))`;
const src=execFileSync(process.platform==='win32'?path.join(process.env.SystemRoot,'System32','WindowsPowerShell','v1.0','powershell.exe'):'pwsh',
  ['-NoProfile','-NonInteractive','-Command',cmd],
  {cwd:path.join(base,'..'),encoding:'utf8',windowsHide:true,timeout:30000});
assert.equal(src.split('%mixed-port%').length,2);
const run={}; vm.runInNewContext(src.replace(/%mixed-port%/g,'7897'),run,{timeout:1500});
let n=0;
function verify(host,direct) {
  const target=direct?'DIRECT':'PROXY 127.0.0.1:7897';
  const result=run.FindProxyForURL('https://'+host+'/lib.nnu.edu.cn/?campus=www.jstor.org',host);
  assert.equal(result,target,host); n++;
}
for(const h of [...site.cn,...site.en,...site.auth]) {verify(h,true);verify(h.toUpperCase()+'.',true)}
const names=Object.keys(run.nnuCampus).map(x=>x.slice(1));
for(const h of names) {
  verify(h,true);
  if(!/^\d+(\.\d+){3}$/.test(h)) verify('journey.'+h,true);
  verify(h+'.not-a-campus.test',false);
}
for (const host of ['nnu.edu.cn','www.njnu.edu.cn','lib.nnu.edu.cn','vpn.nnu.edu.cn','fsso.cnki.net','kns.cnki.net',
  'www.webofscience.com','access.clarivate.com','apps.webofknowledge.com','www.sciencedirect.com','www.jstor.org',
  'localhost','127.0.0.1','127.1.2.3','[::1]','::ffff:192.168.3.4','[fe80::2]','[fd12:abc::2]','local','printer.local',
  'nas.lan','1.2.home.arpa','10.0.0.4','172.16.8.1','172.31.255.255','192.168.1.2','100.64.1.2','100.127.255.254']) verify(host,true);
for (const host of ['www.google.com','scholar.google.com','www.youtube.com','www.baidu.com','nnu.edu.cn.invalid',
  'notnnu.edu.cn','notjstor.org','jstor.org.site.invalid','www.nju.edu.cn','docs.python.org','www.mozilla.org',
  'developer.mozilla.org','www.cloudflare.com','www.microsoft.com','github.com','www.jd.com','x.y.z','chatgpt.com',
  'api.openai.com','172.15.1.2','172.32.1.2','100.63.255.1','100.128.1.1','[2606:4700:4700::1111]','8.8.8.8','192.169.1.1',
  '192.168.1.1.not-a-lan.test','www.elsevier.net.invalid','202.119.108.17','fd03.test']) verify(host,false);
for(let i=0;i<256;i++) verify('fresh-'+i+'.ordinary.test',false);
assert.ok(!/(?:dnsResolve|isResolvable|myIpAddress|isInNet|eval)\s*\(/i.test(src));
console.log('PASS '+n+' PAC decisions, '+new Set([...site.cn,...site.en]).size+' catalog host/IP entries and '+site.auth.length+' associated links. No DNS lookup.');
