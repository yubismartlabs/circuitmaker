const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const context = vm.createContext({});
vm.runInContext(fs.readFileSync('Sources/CircuitMaker/Resources/avr-bridge.js', 'utf8'), context);
const bridge = context.AVRBridge;
const part = (id, kind, value = 0) => ({ id, kind, value, pressed: false, inverted: false, x: 0, y: 0 });
const wire = (from, to) => ({ id: from + to, from, to, color: 'orange' });
const frame = () => JSON.parse(bridge.step(10000));
const program = words => words.flatMap(w=>[w&255,w>>8]).map(b=>b.toString(16).padStart(2,'0')).join('');

test('compiled AVR instructions drive an LED through a resistor', () => {
  // SBI DDRB,5; SBI PORTB,5; RJMP -1
  const circuit = { parts: [part('u','uno'), part('r','resistor',220), part('l','led')],
    wires: [wire('u:D13','r:1'), wire('r:2','l:1'), wire('l:2','u:GND')] };
  bridge.start('259a2d9affcf', JSON.stringify(circuit));
  const result = frame();
  assert.ok(result.brightness.l > 0.7);
  assert.equal(result.warnings.length, 0);
});

test('breadboard banks connect and opposite banks stay isolated', () => {
  const circuit = { parts: [part('p','power',5), part('g','ground'), part('b','breadboard')],
    wires: [wire('p:+','b:hole:A1'), wire('g:GND','b:hole:E1')] };
  bridge.start('ffcf', JSON.stringify(circuit));
  assert.ok(frame().warnings.some(w => w.includes('Power short')));
  circuit.wires[1].to = 'b:hole:F1';
  bridge.start('ffcf', JSON.stringify(circuit));
  assert.equal(frame().warnings.length, 0);
});

test('button closes the connection between its terminals', () => {
  const circuit = { parts: [part('p','power',5), part('g','ground'), part('b','button')],
    wires: [wire('p:+','b:1'), wire('g:GND','b:2')] };
  bridge.start('ffcf', JSON.stringify(circuit));
  assert.equal(frame().warnings.length, 0);
  circuit.parts[2].pressed = true;
  bridge.updateCircuit(JSON.stringify(circuit));
  assert.ok(frame().warnings.some(w => w.includes('Power short')));
});

test('pull-up input reads low when the button is pressed', () => {
  const circuit = { parts: [part('u','uno'), part('b','button')],
    wires: [wire('u:D2','b:1'), wire('b:2','u:GND')] };
  // SBI PORTD,2; IN r16,PIND; RJMP -2
  bridge.start('5a9a09b1fecf', JSON.stringify(circuit));
  frame();
  assert.equal(bridge.readRegister(16) & 4, 4);
  circuit.parts[1].pressed = true;
  bridge.updateCircuit(JSON.stringify(circuit)); frame();
  assert.equal(bridge.readRegister(16) & 4, 0);
});

test('potentiometer drives the ADC conversion', () => {
  const circuit = { parts: [part('u','uno'), part('p','pot',75)],
    wires: [wire('u:5V','p:VCC'), wire('u:GND','p:GND'), wire('p:SIG','u:A0')] };
  const words = [0xe400,0x9300,0x007c,0xec07,0x9300,0x007a,
    ...Array(4000).fill(0),0x9110,0x0078,0x9120,0x0079,0xcfff];
  const hex = words.flatMap(w=>[w&255,w>>8]).map(b=>b.toString(16).padStart(2,'0')).join('');
  bridge.start(hex, JSON.stringify(circuit)); frame();
  const adc = bridge.readRegister(17) | (bridge.readRegister(18)<<8);
  assert.ok(adc >= 760 && adc <= 770, 'ADC reading was '+adc);
});

test('powered relay switches its normally open contact', () => {
  const circuit = { parts: [part('p','power',5), part('g','ground'), part('r','relay'),
      part('res','resistor',220), part('l','led')],
    wires: [wire('p:+','r:VCC'),wire('g:GND','r:GND'),wire('p:+','r:IN'),
      wire('p:+','r:COM'),wire('r:NO','res:1'),wire('res:2','l:1'),wire('l:2','g:GND')] };
  bridge.start('ffcf', JSON.stringify(circuit));
  assert.ok(frame().brightness.l > 0.7);
});

test('UART transmits sketch bytes to the serial monitor', () => {
  const words = [0xe008,0x9300,0x00c1,0xe401,0x9300,0x00c6,0xcfff];
  bridge.start(program(words), JSON.stringify({parts:[part('u','uno')],wires:[]}));
  assert.equal(frame().serial, 'A');
});

test('timer PWM produces intermediate LED brightness', () => {
  const circuit = {parts:[part('u','uno'),part('r','resistor',220),part('l','led')],
    wires:[wire('u:D9','r:1'),wire('r:2','l:1'),wire('l:2','u:GND')]};
  // Set DDRB1, enable Timer 1 PWM on OC1A, prescale 64, OCR1A = 128.
  const words = [0x9a21,0xe801,0x9300,0x0080,0xe00b,0x9300,0x0081,
    0xe800,0x9300,0x0088,0xcfff];
  bridge.start(program(words), JSON.stringify(circuit));
  const level = JSON.parse(bridge.step(200000)).brightness.l;
  assert.ok(level > 0.2 && level < 0.7, 'PWM brightness was '+level);
});

test('custom behavior drives connected pins and receives timer events', () => {
  const custom = {...part('c','custom'), definition:{pins:[{number:'1'}], script:
    'function onEvent(s,e,c){if(e.type==="init"){c.drive("1",5);c.after(1,"off");} if(e.type==="timer")c.drive("1",0);}' }};
  const circuit = {parts:[custom,part('r','resistor',220),part('l','led'),part('g','ground')],
    wires:[wire('c:1','r:1'),wire('r:2','l:1'),wire('l:2','g:GND')]};
  bridge.start('ffcf',JSON.stringify(circuit));
  assert.ok(JSON.parse(bridge.step(8000)).brightness.l > 0.7);
  assert.ok((JSON.parse(bridge.step(24000)).brightness.l || 0) < 0.3);
});

test('I2C device responds only when wired to the Uno bus', () => {
  const custom = {...part('c','custom'), definition:{pins:[{number:'1'},{number:'2'},{number:'3'}], script:
    'function onEvent(s,e,c){if(e.type==="init"){c.i2c(0x48,{sda:"1",scl:"2"});c.drive("3",0);} if(e.type==="i2c"){if(e.operation==="write")c.drive("3",5);return {ack:true};}}' }};
  const circuit = {parts:[part('u','uno'),custom,part('r','resistor',220),part('l','led')],
    wires:[wire('u:A4','c:1'),wire('u:A5','c:2'),wire('c:3','r:1'),wire('r:2','l:1'),wire('l:2','u:GND')]};
  const ldi = v => 0xe000 | ((v&0xf0)<<4) | (v&15);
  const store = addr => [0x9300,addr];
  const words = [ldi(0xa4),...store(0xbc),...Array(20).fill(0),
    ldi(0x90),...store(0xbb),ldi(0x84),...store(0xbc),...Array(20).fill(0),
    ldi(0x55),...store(0xbb),ldi(0x84),...store(0xbc),0xcfff];
  bridge.start(program(words),JSON.stringify(circuit));
  assert.ok(frame().brightness.l > 0.7);
  circuit.wires.shift();
  bridge.start(program(words),JSON.stringify(circuit));
  assert.ok((frame().brightness.l || 0) < 0.01);
});

test('SPI device returns a byte when selected and connected', () => {
  const custom = {...part('c','custom'), definition:{pins:['1','2','3','4'].map(number=>({number})), script:
    'function onEvent(s,e,c){if(e.type==="init")c.spi({mosi:"1",miso:"2",sck:"3",cs:"4"});if(e.type==="spi")return {data:e.data^255};}' }};
  const circuit = {parts:[part('u','uno'),custom],wires:[wire('u:D11','c:1'),wire('u:D12','c:2'),wire('u:D13','c:3'),wire('u:D10','c:4')]};
  const ldi = v => 0xe000 | ((v&0xf0)<<4) | (v&15);
  const store = addr => [0x9300,addr];
  const words = [ldi(4),...store(0x24),ldi(0x50),...store(0x4c),
    ldi(0x12),...store(0x4e),...Array(100).fill(0),0xcfff];
  bridge.start(program(words),JSON.stringify(circuit)); frame();
  assert.equal(bridge.readRegister(0x4e),0xed);
});
