const assert = require('node:assert/strict');
const path = require('node:path');
const { YGOProMessagesHelper } = require(path.resolve(process.argv[2]));
const helper = new YGOProMessagesHelper();
const allowed = ['EXTERNAL_ADDRESS', 'PLAYER_INFO', 'JOIN_GAME'];

function frame(type, payloadLength) {
  const data = Buffer.alloc(3 + payloadLength);
  data.writeUInt16LE(1 + payloadLength);
  data[2] = type;
  return data;
}

async function test() {
  const handshake = [
    frame(0x17, 4),
    frame(0x10, 40),
    frame(0x12, 48),
  ];
  const atLimit = await helper.handleBuffer(Buffer.concat(handshake), 'CTOS', allowed, {}, true);
  assert.deepEqual(atLimit.datas, handshake);
  assert.equal(atLimit.feedback, null, 'a fully consumed handshake at the limit is valid');

  const overLimit = await helper.handleBuffer(
    Buffer.concat([...handshake, handshake[0]]), 'CTOS', allowed, {}, true
  );
  assert.equal(overLimit.feedback.type, 'OVERSIZE');

  const wrongPhase = await helper.handleBuffer(frame(0x16, 12), 'CTOS', allowed, {}, true);
  assert.equal(wrongPhase.feedback.type, 'INVALID_PACKET');
  for (const direction of ['CTOS', 'STOC']) {
    const stream = Buffer.concat(handshake);
    const socket = {};
    const params = {client: socket, server: socket};
    const parse = chunk => helper.handleBuffer(chunk, direction, direction === 'CTOS' ? allowed : null,
                                             params, direction === 'CTOS');
    for (let i = 1; i < stream.length; ++i) {
      const a = await parse(stream.subarray(0, i));
      const b = await parse(stream.subarray(i));
      assert.equal(a.feedback, null);
      assert.equal(b.feedback, null);
      assert.deepEqual([...a.datas, ...b.datas], handshake);
    }
    const frames = [];
    for (const byte of stream) {
      const part = await parse(Buffer.of(byte));
      assert.equal(part.feedback, null);
      frames.push(...part.datas);
    }
    assert.deepEqual(frames, handshake);
    for (const invalid of [Buffer.alloc(2), frame(0, 0)])
      assert.equal((await parse(invalid)).feedback.type, 'INVALID_PACKET');
    assert.equal((await parse(handshake[0])).feedback, null);
  }
  for (const invalid of [frame(255, 4), frame(0x17, 0), frame(0x10, 2), frame(0x12, 1)])
    assert.equal((await helper.handleBuffer(invalid, 'CTOS', allowed, {}, true)).feedback.type, 'INVALID_PACKET');
  const {EventEmitter} = require('node:events');
  const a = new EventEmitter(), b = new EventEmitter();
  const first = handshake[1];
  await helper.handleBuffer(first.subarray(0, 5), 'CTOS', null, {client:a});
  assert.deepEqual((await helper.handleBuffer(first, 'CTOS', null, {client:b})).datas, [first]);
  assert.deepEqual((await helper.handleBuffer(first, 'STOC', null, {server:a})).datas, [first]);
  assert.deepEqual((await helper.handleBuffer(first.subarray(5), 'CTOS', null, {client:a})).datas, [first]);
  const max = frame(1, 65534);
  await helper.handleBuffer(max.subarray(0, 2), 'STOC', null, {server:b});
  assert.deepEqual((await helper.handleBuffer(max.subarray(2), 'STOC', null, {server:b, client:a})).datas, [max]);
  await helper.handleBuffer(Buffer.of(1), 'CTOS', null, {client:a});
  a.emit('close');
  assert.equal(a.listenerCount('close'), 0);
  assert.deepEqual((await helper.handleBuffer(first, 'CTOS', null, {client:a})).datas, [first]);
  const originalTimer = global.setTimeout;
  let expire, destroyed = 0;
  try {
    global.setTimeout = (callback, ms) => {
      assert.equal(ms, 10000);
      assert(!expire, 'deadline must not reset on a slow stream');
      expire = callback;
      return {unref() {}};
    };
    const client = {destroy() { ++destroyed; }};
    await helper.handleBuffer(first.subarray(0, 1), 'CTOS', null, {client});
    await helper.handleBuffer(first.subarray(1, 4), 'CTOS', null, {client});
    expire();
    assert.equal(destroyed, 1);
    assert.deepEqual((await helper.handleBuffer(first, 'CTOS', null, {client})).datas, [first]);
  } finally {
    global.setTimeout = originalTimer;
  }
  console.log('Stream fragmentation, connection isolation and handshake tests passed');
}

test().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
