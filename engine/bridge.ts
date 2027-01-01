import {
  CPU, avrInstruction, AVRIOPort, portBConfig, portCConfig, portDConfig,
  AVRTimer, timer0Config, timer1Config, timer2Config, AVRADC, adcConfig,
  AVRUSART, usart0Config, PinState, AVRTWI, twiConfig, AVRSPI, spiConfig
} from 'avr8js';

type Definition = { pins: {number:string}[]; script:string; spice?:unknown };
type Part = { id: string; kind: string; value: number; pressed: boolean; inverted: boolean; definition?:Definition };
type Wire = { id: string; from: string; to: string; color: string };
type Circuit = { parts: Part[]; wires: Wire[]; netLabels?:{endpoint:string;name:string}[] };
let cpu: CPU, ports: AVRIOPort[], adc: AVRADC, uart: AVRUSART;
let circuit: Circuit = { parts: [], wires: [] };
let serial = '', dirty = true;
let readings: Record<string, number> = {}, warnings: string[] = [];
let brightness: Record<string, number> = {};
let lastLevels: Record<string, number> = {}, energy: Record<string, number> = {};
let lastCycle = 0;
let relayStates: Record<string, boolean> = {};
let buzzerHigh: Record<string, boolean> = {}, buzzerEdges: Record<string, number> = {};
let rxQueue: number[] = [];
let nets: Record<string,string> = {};
let spiceDrives: Record<string,number> = {};
type Behavior = { signature:string; state:any; handler:Function; drives:Record<string,number>;
  voltages:Record<string,number>; timers:{cycle:number; token:any}[];
  i2c?:{address:number; sda:string; scl:string}; spi?:{mosi:string; miso:string; sck:string; cs:string} };
let behaviors: Record<string,Behavior> = {};
let behaviorErrors: string[] = [];
let nextTimer=Infinity;
function syncBehaviors() {
  const next:Record<string,Behavior> = {};
  for (const p of circuit.parts) {
    if (p.kind !== 'custom' || !p.definition?.script.trim()) continue;
    const signature=JSON.stringify(p.definition);
    if (behaviors[p.id]?.signature===signature) { next[p.id]=behaviors[p.id]; continue; }
    try {
      const handler=new Function(p.definition.script+'\n; return onEvent;')();
      if (typeof handler !== 'function') throw new Error('onEvent is missing');
      next[p.id]={signature,state:{},handler,drives:{},voltages:{},timers:[]};
    } catch (e) { behaviorErrors.push('Component '+p.id+': '+String(e)); }
  }
  behaviors=next;
  for (const id of Object.keys(next)) if (!(next[id] as any).initialized) {
    (next[id] as any).initialized=true; event(id,{type:'init'});
  }
}
function event(id:string, e:any):any {
  const b=behaviors[id]; if (!b) return undefined;
  const part=circuit.parts.find(p=>p.id===id);
  const valid=(pin:string)=>!!part?.definition?.pins.some(p=>p.number===String(pin));
  const context={
    readVoltage:(pin:string)=>b.voltages[String(pin)] ?? 0,
    drive:(pin:string,v:number)=>{ pin=String(pin); if (valid(pin) && Number.isFinite(v)) {
      v=Math.max(0,Math.min(5,v)); if (b.drives[pin]!==v) { b.drives[pin]=v; dirty=true; }
    }},
    highZ:(pin:string)=>{ if (String(pin) in b.drives) { delete b.drives[String(pin)]; dirty=true; } },
    after:(ms:number,token:any)=>{ if (Number.isFinite(ms) && ms>=0 && b.timers.length<128)
      { const cycle=(cpu?.cycles||0)+Math.max(1,Math.round(ms*16000));
        b.timers.push({cycle,token}); nextTimer=Math.min(nextTimer,cycle); } },
    i2c:(address:number,pins:{sda:string;scl:string})=>{ if (address>=0 && address<128 && valid(pins.sda) && valid(pins.scl))
      b.i2c={address,sda:String(pins.sda),scl:String(pins.scl)}; },
    spi:(pins:{mosi:string;miso:string;sck:string;cs:string})=>{ if (Object.values(pins).every(valid))
      b.spi={mosi:String(pins.mosi),miso:String(pins.miso),sck:String(pins.sck),cs:String(pins.cs)}; }
  };
  try { return b.handler(b.state,e,context); }
  catch (error) { behaviorErrors.push('Component '+id+': '+String(error)); delete behaviors[id]; dirty=true; }
}
function connected(a:string,b:string) { return nets[a]!==undefined && nets[a]===nets[b]; }
function busConnected(id:string,pins:Record<string,string>,boardPins:Record<string,string>) {
  const uno=circuit.parts.find(p=>p.kind==='uno');
  return !!uno && Object.keys(boardPins).every(k=>connected(id+':'+pins[k],uno.id+':'+boardPins[k]));
}
function i2cEvent(address:number,operation:string,data=0):any {
  for (const id of Object.keys(behaviors)) {
    const pins=behaviors[id].i2c;
    if (pins?.address===address && busConnected(id,pins,{sda:'A4',scl:'A5'}))
      return event(id,{type:'i2c',address,operation,data});
  }
}
function spiEvent(data:number):number {
  const uno=circuit.parts.find(p=>p.kind==='uno');
  for (const id of Object.keys(behaviors)) {
    const pins=behaviors[id].spi;
    if (pins && busConnected(id,{mosi:pins.mosi,miso:pins.miso,sck:pins.sck},{mosi:'D11',miso:'D12',sck:'D13'}) &&
        uno && [...Array.from({length:14},(_,i)=>'D'+i),...Array.from({length:6},(_,i)=>'A'+i)]
          .some(pin=>connected(id+':'+pins.cs,uno.id+':'+pin)) && (readings[id+':'+pins.cs]||0)<2.5) {
      const reply=event(id,{type:'spi',data});
      if (Number.isFinite(reply?.data)) return reply.data & 255;
    }
  }
  return 255;
}
const pinMap: [number, number][] = [
  [2,0],[2,1],[2,2],[2,3],[2,4],[2,5],[2,6],[2,7],
  [0,0],[0,1],[0,2],[0,3],[0,4],[0,5],
  [1,0],[1,1],[1,2],[1,3],[1,4],[1,5]
];
function pins(p: Part): string[] {
  switch (p.kind) {
    case 'uno': return [...Array.from({length: 14}, (_,i)=>'D'+i), ...Array.from({length:6},(_,i)=>'A'+i), '5V','3V3','GND','RESET','VIN','AREF'];
    case 'led': case 'resistor': case 'button': case 'buzzer': return ['1','2'];
    case 'rgb': return ['R','G','B','COM'];
    case 'pot': return ['VCC','SIG','GND'];
    case 'relay': return ['VCC','GND','IN','COM','NO','NC'];
    case 'power': return ['+'];
    case 'ground': return ['GND'];
    case 'custom': return p.definition?.pins.map(pin=>pin.number) ?? [];
    default: return [];
  }
}
// A breadboard hole endpoint is stored as boardID:hole:A1 or boardID:hole:plus1.
function netName(endpoint: string): string {
  const m = endpoint.match(/^(.+):hole:([A-J]|plus|minus|plus2|minus2)(\d+)$/);
  if (!m) return endpoint;
  const col = m[2], row = Number(m[3]);
  if ('ABCDE'.includes(col) && col.length === 1) return m[1]+':bank:L'+row;
  if ('FGHIJ'.includes(col) && col.length === 1) return m[1]+':bank:R'+row;
  return m[1]+':rail:'+col;
}
function solve(settle = 0) {
  dirty = false;
  const parent = new Map<string,string>();
  function root(a: string): string {
    if (!parent.has(a)) parent.set(a,a);
    const b = parent.get(a)!;
    if (b !== a) parent.set(a,root(b));
    return parent.get(a)!;
  }
  function join(a: string,b: string) { parent.set(root(netName(a)),root(netName(b))); }
  for (const p of circuit.parts) for (const pin of pins(p)) root(p.id+':'+pin);
  for (const w of circuit.wires) join(w.from,w.to);
  for (const label of circuit.netLabels ?? []) join(label.endpoint,'label:'+label.name);
  for (const p of circuit.parts) if (p.kind === 'button' && p.pressed) join(p.id+':1',p.id+':2');
  // Relay contacts are updated from the previous solve, then settled once.
  for (const p of circuit.parts) if (p.kind === 'relay') {
    join(p.id+':COM',p.id+':'+(relayStates[p.id] ? 'NO' : 'NC'));
  }
  const names = [...new Set([...parent.keys()].map(root))];
  const index = new Map(names.map((n,i)=>[n,i]));
  const idx = (s: string) => index.get(root(netName(s)))!;
  nets={}; for (const key of parent.keys()) nets[key]=root(key);
  const n = names.length;
  if (n > 250) { warnings = ['Circuit exceeds the 250 node simulation limit.']; return; }
  type Edge = { a: number; b: number; g: number; drop: number; key?: string };
  const edges: Edge[] = [];
  const sources: {i:number; v:number; r:number}[] = [];
  const notes = new Set<string>();
  const edge = (a:string,b:string,r:number,drop=0,key?:string) => edges.push({a:idx(a),b:idx(b),g:1/Math.max(0.1,r),drop,key});
  const source = (a:string,v:number,r=0.1) => sources.push({i:idx(a),v,r});
  const uno = circuit.parts.find(p=>p.kind==='uno');
  for (const p of circuit.parts) {
    const k = (s:string)=>p.id+':'+s;
    if (p.kind === 'power') source(k('+'),p.value === 3.3 ? 3.3 : 5);
    if (p.kind === 'ground') source(k('GND'),0);
    if (p.kind === 'resistor') edge(k('1'),k('2'),Math.max(1,p.value || 220));
    if (p.kind === 'pot') {
      const fraction = Math.max(0.001,Math.min(0.999,p.value/100));
      edge(k('VCC'),k('SIG'),10000*(1-fraction));
      edge(k('SIG'),k('GND'),10000*fraction);
    }
    if (p.kind === 'led') edge(k('1'),k('2'),20,1.9,p.id);
    if (p.kind === 'rgb') for (const c of ['R','G','B']) edge(k(c),k('COM'),20,c==='R'?1.9:2.8,p.id+':'+c);
    if (p.kind === 'buzzer') edge(k('1'),k('2'),1000,0,p.id);
    if (p.kind === 'relay') { /* Module input is high impedance. */ }
    if (p.kind === 'custom') {
      for (const [pin,v] of Object.entries(behaviors[p.id]?.drives ?? {})) source(k(pin),v,25);
      for (const pin of pins(p)) if (spiceDrives[k(pin)] !== undefined) source(k(pin),spiceDrives[k(pin)],1000);
    }
    if (p.kind === 'uno' && cpu) {
      source(k('5V'),5); source(k('3V3'),3.3); source(k('GND'),0);
      source(k('RESET'),5,10000);
      for (let i=0;i<20;i++) {
        const [port,bit]=pinMap[i], state=ports[port].pinState(bit);
        const label = i<14 ? 'D'+i : 'A'+(i-14);
        if (state === PinState.High) source(k(label),5,25);
        else if (state === PinState.Low) source(k(label),0,25);
        else if (state === PinState.InputPullUp) source(k(label),5,30000);
      }
    }
  }
  const active = edges.map(e=>e.drop===0);
  let volts = Array(n).fill(0) as number[];
  for (let iteration=0;iteration<12;iteration++) {
    const a = Array.from({length:n},()=>new Float64Array(n+1));
    for (let i=0;i<n;i++) a[i][i]=1e-9;
    for (const s of sources) { const g=1/s.r; a[s.i][s.i]+=g; a[s.i][n]+=g*s.v; }
    edges.forEach((e,i)=>{
      if (!active[i] || e.a===e.b) return;
      a[e.a][e.a]+=e.g; a[e.b][e.b]+=e.g;
      a[e.a][e.b]-=e.g; a[e.b][e.a]-=e.g;
      a[e.a][n]+=e.g*e.drop; a[e.b][n]-=e.g*e.drop;
    });
    for (let i=0;i<n;i++) {
      let pivot=i;
      for (let j=i+1;j<n;j++) if (Math.abs(a[j][i])>Math.abs(a[pivot][i])) pivot=j;
      [a[i],a[pivot]]=[a[pivot],a[i]];
      const d=a[i][i]; if (Math.abs(d)<1e-15) continue;
      for (let j=i;j<=n;j++) a[i][j]/=d;
      for (let k=0;k<n;k++) if (k!==i) {
        const f=a[k][i]; if (!f) continue;
        for (let j=i;j<=n;j++) a[k][j]-=f*a[i][j];
      }
    }
    volts=a.map(row=>row[n]);
    let changed=false;
    edges.forEach((e,i)=>{
      if (!e.drop) return;
      const on=volts[e.a]-volts[e.b]>e.drop+1e-6;
      if (on!==active[i]) { active[i]=on; changed=true; }
    });
    if (!changed) break;
  }
  readings={};
  for (const key of parent.keys()) readings[key]=volts[idx(key)] || 0;
  lastLevels={};
  edges.forEach((e,i)=>{
    if (!e.key) return;
    const current=active[i] ? Math.max(0,(volts[e.a]-volts[e.b]-e.drop)*e.g) : 0;
    lastLevels[e.key]=Math.min(1,current/(e.drop ? 0.015 : 0.005));
    if (e.drop && current>0.03) notes.add('LED current is high. Add or increase a series resistor.');
  });
  for (const p of circuit.parts.filter(p=>p.kind==='buzzer')) {
    const high=(lastLevels[p.id] || 0)>0.5;
    if (buzzerHigh[p.id] !== undefined && buzzerHigh[p.id] !== high)
      buzzerEdges[p.id]=(buzzerEdges[p.id] || 0)+1;
    buzzerHigh[p.id]=high;
  }
  const supplyByNode = new Map<number,number[]>();
  for (const s of sources.filter(s=>s.r<1)) {
    const list=supplyByNode.get(s.i)||[]; list.push(s.v); supplyByNode.set(s.i,list);
  }
  if ([...supplyByNode.values()].some(v=>Math.max(...v)-Math.min(...v)>0.5))
    notes.add('Power short detected. Check your supply and ground connections.');
  if (uno && cpu) {
    const driven = new Set(sources.map(s=>s.i));
    let expanded=true;
    while (expanded) {
      expanded=false;
      edges.forEach((e,i)=>{
        if (!active[i]) return;
        if (driven.has(e.a) && !driven.has(e.b)) { driven.add(e.b); expanded=true; }
        if (driven.has(e.b) && !driven.has(e.a)) { driven.add(e.a); expanded=true; }
      });
    }
    for (let i=0;i<20;i++) {
      const [port,bit]=pinMap[i];
      const label=i<14?'D'+i:'A'+(i-14);
      const v=readings[uno.id+':'+label] || 0;
      const state=ports[port].pinState(bit);
      const terminal=uno.id+':'+label;
      if (state===PinState.Input && !driven.has(idx(terminal)) &&
          circuit.wires.some(w=>w.from===terminal || w.to===terminal))
        notes.add(label+' has a floating input. Connect a signal or enable INPUT_PULLUP.');
      if ((state===PinState.High && v<3) || (state===PinState.Low && v>2))
        notes.add('Conflicting signals on '+label+'.');
      ports[port].setPin(bit,v>=2.5);
      if (i>=14) adc.channelValues[i-14]=Math.max(0,Math.min(5,v));
    }
  }
  warnings=[...notes];
  for (const p of circuit.parts) {
    const b=behaviors[p.id]; if (!b) continue;
    for (const pin of pins(p)) {
      const voltage=readings[p.id+':'+pin] || 0;
      if (b.voltages[pin] === undefined || Math.abs(b.voltages[pin]-voltage)>0.01) {
        b.voltages[pin]=voltage; event(p.id,{type:'pin',pin,voltage});
      }
    }
  }
  let changed=false;
  for (const p of circuit.parts.filter(p=>p.kind==='relay')) {
    const powered=(readings[p.id+':VCC'] || 0)-(readings[p.id+':GND'] || 0)>3;
    const signal=(readings[p.id+':IN'] || 0)-(readings[p.id+':GND'] || 0)>2.5;
    const state=powered && (signal !== !!p.inverted);
    if (!!relayStates[p.id] !== state) { relayStates[p.id]=state; changed=true; }
  }
  if (changed && settle<4) solve(settle+1);
  else if (changed) warnings.push('Relay feedback did not settle.');
}
export function start(hex: string, json: string) {
  const flash=new Uint8Array(32768);
  for (let i=0;i<Math.min(hex.length/2,flash.length);i++) flash[i]=parseInt(hex.slice(i*2,i*2+2),16);
  cpu=new CPU(new Uint16Array(flash.buffer));
  ports=[new AVRIOPort(cpu,portBConfig),new AVRIOPort(cpu,portCConfig),new AVRIOPort(cpu,portDConfig)];
  new AVRTimer(cpu,timer0Config); new AVRTimer(cpu,timer1Config); new AVRTimer(cpu,timer2Config);
  adc=new AVRADC(cpu,adcConfig);
  uart=new AVRUSART(cpu,usart0Config,16000000);
  uart.onByteTransmit=(byte)=>{ if (serial.length<65536) serial+=String.fromCharCode(byte); };
  const twi=new AVRTWI(cpu,twiConfig,16000000);
  let address=-1;
  twi.eventHandler={
    start:()=>twi.completeStart(), stop:()=>{ address=-1; twi.completeStop(); },
    connectToSlave:(addr:number,write:boolean)=>{
      address=addr; const reply=i2cEvent(addr,write?'startWrite':'startRead');
      twi.completeConnect(!!reply?.ack);
    },
    writeByte:(data:number)=>{ const reply=i2cEvent(address,'write',data); twi.completeWrite(!!reply?.ack); },
    readByte:()=>{ const reply=i2cEvent(address,'read'); twi.completeRead(Number.isFinite(reply?.data)?reply.data & 255:255); }
  };
  const spi=new AVRSPI(cpu,spiConfig,16000000);
  spi.onByte=(data:number)=>{
    const response=spiEvent(data);
    cpu.addClockEvent(()=>spi.completeTransfer(response),spi.transferCycles);
  };
  for (const port of ports) port.addListener(()=>{ dirty=true; });
  circuit=JSON.parse(json); serial=''; energy={}; brightness={}; lastLevels={}; lastCycle=0;
  relayStates={}; buzzerHigh={}; buzzerEdges={}; rxQueue=[]; behaviors={}; behaviorErrors=[]; spiceDrives={}; nextTimer=Infinity;
  (step as any).previous=0; dirty=true; syncBehaviors(); solve();
}
export function updateCircuit(json: string) { circuit=JSON.parse(json); dirty=true; syncBehaviors(); }
export function spiceInputs():string {
  const result:Record<string,Record<string,number>>={};
  for (const p of circuit.parts) if (p.definition?.spice) {
    result[p.id]={}; for (const pin of pins(p)) result[p.id][pin]=readings[p.id+':'+pin] || 0;
  }
  return JSON.stringify(result);
}
export function setSpiceOutputs(json:string) { spiceDrives=JSON.parse(json); dirty=true; }
// Register inspection is useful for simulator diagnostics and integration tests.
export function readRegister(address: number): number { return cpu.data[address] ?? 0; }
export function sendSerial(text: string) {
  for (let i=0;i<text.length;i++) rxQueue.push(text.charCodeAt(i)&255);
}
export function step(budget: number): string {
  const end=cpu.cycles+Math.max(1,Math.min(budget,2000000));
  while (cpu.cycles<end) {
    if (cpu.cycles>=nextTimer) {
      nextTimer=Infinity;
      for (const id of Object.keys(behaviors)) {
        const b=behaviors[id];
        const due=b.timers.filter(t=>t.cycle<=cpu.cycles);
        b.timers=b.timers.filter(t=>t.cycle>cpu.cycles);
        for (const timer of b.timers) nextTimer=Math.min(nextTimer,timer.cycle);
        for (const timer of due) event(id,{type:'timer',token:timer.token});
      }
    }
    if (rxQueue.length && uart.rxBusy === false && uart.rxEnable) uart.writeByte(rxQueue.shift()!);
    if (dirty) {
      const elapsed=cpu.cycles-lastCycle;
      for (const key of Object.keys(lastLevels)) energy[key]=(energy[key]||0)+lastLevels[key]*elapsed;
      lastCycle=cpu.cycles;
      solve();
    }
    avrInstruction(cpu); cpu.tick();
  }
  const elapsed=cpu.cycles-lastCycle;
  for (const key of Object.keys(lastLevels)) energy[key]=(energy[key]||0)+lastLevels[key]*elapsed;
  const windowCycles=cpu.cycles-(step as any).previous || cpu.cycles;
  brightness={};
  for (const key of Object.keys(energy)) brightness[key]=Math.min(1,(energy[key]||0)/Math.max(1,windowCycles));
  (step as any).previous=cpu.cycles;
  lastCycle=cpu.cycles; energy={};
  const tones: Record<string,number> = {};
  for (const key of Object.keys(buzzerEdges)) {
    if (buzzerEdges[key]>=4) tones[key]=Math.min(20000,buzzerEdges[key]*8000000/Math.max(1,windowCycles));
  }
  buzzerEdges={};
  const result=JSON.stringify({brightness,tones,serial,warnings:[...warnings,...behaviorErrors.slice(-20)],cycles:cpu.cycles});
  serial='';
  return result;
}
