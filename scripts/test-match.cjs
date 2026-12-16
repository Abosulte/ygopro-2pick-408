// Run in the assembled srvpro directory. No admin credentials required.
'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const net = require('node:net');
const path = require('node:path');
const runtime = require('node:module').createRequire(path.resolve('package.json'));
const P = runtime('ygopro-msg-encode');
const Deck = runtime('ygopro-deck-encode').default;
const {port,version} = runtime('./config/config.json');
const id = require('node:crypto').randomBytes(4).toString('hex');
const abort = process.env.ABORT_DRAFT === '1';
const pass = 'M#' + id;
const ready = new Set(), replays = [], sockets = [];
const observed = [];
let surrender, playerEnded = false, observerEnded = false, wins = 0;
const timeout = setTimeout(() => { throw Error('match timed out'); }, 60000);

function finish() {
  if (!playerEnded || !observerEnded) return;
  assert.equal(wins, abort ? 1 : 3);
  assert.equal(replays.length, abort ? 0 : 3);
  assert.deepEqual(observed, replays, 'spectator vs player recordings');
  clearTimeout(timeout);
  sockets.forEach(socket => socket.destroy());
  console.log(abort ? 'Interrupted draft ended for players and spectator without a placeholder replay'
                    : 'BO3: private picks, deck reuse, draws and late spectator replays passed');
}

function connect(seat) {
  const s = net.connect(port, '127.0.0.1');
  sockets.push(s);
  const send = packet => s.write(packet.toFullPayload());
  const respond = response => send(new P.YGOProCtosResponse().fromPartial({response}));
  s.on('connect', () => {
    const info = new P.YGOProCtosPlayerInfo().fromPartial({name:'Draft'+seat+id}).toFullPayload();
    s.write(info.subarray(0, 1));
    setTimeout(() => {
      s.write(info.subarray(1));
      send(new P.YGOProCtosJoinGame().fromPartial({version, pass}));
    }, 25);
  });
  let pending = Buffer.alloc(0), game = 0, turn = 0, player, draws, disabled, picks = 0, confirms = 0;
  s.on('data', chunk => {
    pending = Buffer.concat([pending, chunk]);
    while (pending.length >= 3) {
      const size = pending.readUInt16LE() + 2;
      if (pending.length < size) break;
      const frame = pending.subarray(0, size);
      pending = pending.subarray(size);
      handle(frame);
    }
  });
  function surrenderWithObserver() {
    if (game > 1) return send(new P.YGOProCtosSurrender());
    if (surrender) return;
    surrender = () => send(new P.YGOProCtosSurrender());
    connect(2);
  }
  function handle(frame) {
    const type = frame[2], data = frame.subarray(3);
    const is = cls => type === cls.identifier;
    const parse = cls => new cls().fromFullPayload(frame);
    if (process.env.TRACE) console.log(seat,game,type,data.subarray(0,12).toString('hex'));
    if (is(P.YGOProStocErrorMsg)) throw Error(frame.toString('hex'));
    if (seat === 2) {
      if (is(P.YGOProStocGameMsg) && data[0] === 4 && ++game === 1) {
        assert(parse(P.YGOProStocGameMsg).msg.observerFlag);
        surrender();
      }
      if (is(P.YGOProStocGameMsg) && data[0] === 5) ++wins;
      if (is(P.YGOProStocReplay)) {
        assert.equal(wins, observed.length + 1, 'missing spectator WIN before replay');
        observed.push(data);
      }
      if (is(P.YGOProStocDuelEnd)) {
        observerEnded = true;
        finish();
      }
      return;
    }
    if (is(P.YGOProStocJoinGame)) {
      assert.equal(parse(P.YGOProStocJoinGame).info.mode, 1);
      const deck = Deck.fromYdkString('#main\n89631139\n#extra\n!side\n');
      send(new P.YGOProCtosUpdateDeck().fromPartial({deck}));
      if (!seat) connect(1);
    }
    if (!seat && is(P.YGOProStocHsPlayerChange)) {
      const change = parse(P.YGOProStocHsPlayerChange);
      if (change.playerState === P.PlayerChangeState.READY && ready.size < 2) {
        ready.add(change.playerPosition);
        if (ready.size === 2) send(new P.YGOProCtosHsStart());
      }
    }
    if (is(P.YGOProStocSelectHand))
      send(new P.YGOProCtosHandResult().fromPartial({res: seat ? P.HandResult.SCISSORS : P.HandResult.ROCK}));
    // The previous loser chooses first, swapping seats in both subsequent games.
    if (is(P.YGOProStocSelectTp))
      send(new P.YGOProCtosTpResult().fromPartial({res:P.TurnPlayerResult.FIRST}));
    if (is(P.YGOProStocTimeLimit) && data[0] === player) send(new P.YGOProCtosTimeConfirm());
    if (!seat && is(P.YGOProStocDuelEnd)) {
      playerEnded = true;
      return finish();
    }
    if (!seat && is(P.YGOProStocReplay)) {
      assert(!abort, 'interrupted draft sent an invalid replay');
      replays.push(data);
      if (process.env.REPLAY_DIR) fs.writeFileSync(path.join(process.env.REPLAY_DIR, game+'.yrp'), data);
    }
    if (!is(P.YGOProStocGameMsg)) return;
    switch (data[0]) {
      case 4: // MSG_START
        game++;
        turn = 0;
        draws = [0,0];
        disabled = false;
        player = data[1] & 1;
        assert.equal(player, seat ^ (game%2));
        break;
      case 14: // Decline the first pair of theme packs.
        assert.equal(game,1);
        return respond(Buffer.of(1,0,0,0));
      case 15: // Select the first four cards, or none in the optional trim.
        assert.equal(game,1);
        assert.equal(data[1],player);
        if (abort) return surrenderWithObserver();
        if (data[3] === 4) {
          assert(data[5] >= 8);
          picks++;
          return respond(Buffer.of(4,0,1,2,3));
        }
        assert.equal(data[3],0);
        return respond(Buffer.of(0));
      case 26:
        assert.equal(game,1);
        assert.equal(data[1],player);
        return respond(Buffer.of(1,0));
      case 31:
        if (turn <= 1) {
          assert.equal(game,1);
          assert.equal(data[1],player, 'private confirmation leaked');
          confirms++;
        }
        break;
      case 40: turn++; break;
      case 56: // MSG_FIELD_DISABLED
        disabled = (data.readUInt32LE(1) & 0x600060) === 0x600060;
        break;
      case 90:
        if (turn <= 1) draws[data[1]] += data[2];
        break;
      case 11:
        assert.equal(picks,6);
        assert(confirms >= 8);
        assert(disabled, 'both shared zones must be disabled in every game');
        assert.deepEqual(draws,[5,5]);
        if (turn === 2) return surrenderWithObserver();
        assert.equal(turn,1);
        return respond(Buffer.of(7,0,0,0));
      case 16: return respond(Buffer.of(255,255,255,255));
      default: {
        const msg = parse(P.YGOProStocGameMsg).msg;
        if (msg instanceof P.YGOProMsgResponseBase) return respond(msg.defaultResponse());
      }
    }
  }
}
connect(0);
