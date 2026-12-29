// Opt-in integration check. Isolated random namespace on the existing Realtime
// project, no Discord messages, no bot credential, no persistent room state.
import { spawn } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { createInterface } from 'node:readline';
import { once } from 'node:events';
import { strict as assert } from 'node:assert';
import { guildDirectory, discover, exchange } from './invite/lib/directory.js';
if (process.argv.length !== 3 || process.argv[2] !== '--online') throw Error('Pass --online to test Realtime');
process.env.ERI_DISCORD_DIRECTORY_KEY = randomBytes(32).toString('hex');
const server = guildDirectory('1000000000000000001');
const other = guildDirectory('1000000000000000002');
const { key, suffix } = exchange(server.ticket);
const child = spawn('dart', ['tools/watch_party/verify_directory.dart','--fixture'], {stdio:['pipe','pipe','inherit']});
const exit = once(child, 'exit');
const lines = createInterface({input:child.stdout})[Symbol.asyncIterator]();
const send = text => child.stdin.write(text+'\n');
async function find(server, count) {
  const start = performance.now();
  const rooms = await discover(server.key);
  assert.equal(rooms.length,count);
  console.log('PASS · '+count+' active · '+Math.round(performance.now()-start)+' ms');
  return rooms;
}
try {
  send(JSON.stringify([suffix,key,'Test']));
  assert.equal((await lines.next()).value,'ready');
  const rooms = await find(server,2);
  await find(other,0);
  for (const approval of [false,true]){
    const room = rooms.find(x=>x.approval===approval);
    assert.ok(room && room.title.endsWith('流れ星') && room.people===(approval?2:1) &&
      room.episode===(approval?4:3));
    send(room.code);
    assert.equal((await lines.next()).value,'hidden');
    console.log('PASS · '+(approval?'approval':'public')+' · directory → lobby → admission → hidden');
    await find(server,approval?0:1);
  }
  send('close');
  child.stdin.end();
  assert.equal((await exit)[0],0);
} finally {
  if (child.exitCode===null) child.kill();
}
