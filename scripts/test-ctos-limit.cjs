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
  console.log('CTOS budget regression test passed');
}

test().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
