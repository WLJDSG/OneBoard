"use strict";
const output = document.getElementById("result");
const run = document.getElementById("go");
const call = (path, body) => fetch(path, {method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify(body)});
async function selected(pc) {
  const stats = await pc.getStats();
  const transport = Array.from(stats.values()).find(s => s.type === "transport" && s.selectedCandidatePairId);
  const pair = transport && stats.get(transport.selectedCandidatePairId);
  return pair && pair.state === "succeeded" && stats.get(pair.localCandidateId)?.candidateType === "relay"
    && stats.get(pair.remoteCandidateId)?.candidateType === "relay";
}
async function probe(peers) {
  const [a,b] = peers;
  const channel = a.createDataChannel("synthetic");
  const payload = crypto.getRandomValues(new Uint8Array(4096));
  const ack = new Promise((resolve, reject) => {
    channel.binaryType = "arraybuffer";
    channel.onopen = () => channel.send(payload);
    channel.onmessage = ({data}) => {
      const returned = new Uint8Array(data);
      if (returned.length === payload.length && payload.every((v,i)=>v===returned[i])) resolve();
      else reject();
    };
    b.ondatachannel = ({channel:c}) => {
      c.binaryType="arraybuffer";
      c.onmessage=({data})=>{ if (data.byteLength===4096) c.send(data); };
    };
  });
  const gather = async (pc, desc) => {
    const done = new Promise(resolve => {
      pc.onicegatheringstatechange = () => {if (pc.iceGatheringState==="complete") resolve();};
    });
    await pc.setLocalDescription(desc);
    if (pc.iceGatheringState!=="complete") await done;
    if (!pc.localDescription.sdp.includes(" typ relay")) throw Error("未得到中继候选地址");
    return pc.localDescription;
  };
  await b.setRemoteDescription(await gather(a, await a.createOffer()));
  await a.setRemoteDescription(await gather(b, await b.createAnswer()));
  await ack;
  if (!await selected(a) || !await selected(b)) throw Error("未能确认两端均选中中继路径");
}
run.onclick = async () => {
  const kid = document.getElementById("kid"), secret = document.getElementById("secret");
  if (!kid.value.trim() || !secret.value.trim()) return;
  run.disabled=true;
  output.textContent="正在申请两份临时凭证…";
  const pending = call("start",{id:kid.value,secret:secret.value});
  kid.value = secret.value = "";
  const peers = [];
  let timer;
  try {
    const response = await pending;
    const rows = await response.json();
    if (!response.ok) {
      output.textContent=rows.code ? "Cloudflare 未签发凭证，HTTP "+rows.code : "请检查密钥和本机网络后重新启动测试。";
      return;
    }
    output.textContent="已签发临时凭证，正在验证真实中继路径…";
    for (const row of rows) peers.push(new RTCPeerConnection({iceServers:[row],iceTransportPolicy:"relay"}));
    await Promise.race([probe(peers),new Promise((_,reject)=>{timer=setTimeout(reject,25000);})]);
    output.textContent="验证通过。两端均选中 TURN 中继，收发合计 8 KiB，内容一致。该结果未验证超额停用。";
  } catch {
    output.textContent="验证未通过。未完成双端中继路径和回传内容核验。";
  } finally {
    clearTimeout(timer);
    peers.forEach(p=>p.close());
    await call("end",{}).catch(()=>{});
  }
};
