import { readFileSync } from 'node:fs';
import { decodeRoutes, estimate, routeLength } from "../routes";
import { addPlace, decodeLibrary, emptyLibrary, key, place, record, validPoint } from '../places';
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { Controller, recoveryHint, validPlan, type Status, Mock, elapsed, parsePoint, stations } from '../simulator';

const point = { latitude: -90, longitude: 180 };
test('境界、負数、ゼロ', () => {
  assert.deepEqual(parsePoint(' -90 ', '180'), point);
  assert.deepEqual(parsePoint('90', '-180'), { latitude: 90, longitude: -180 });
  assert.deepEqual(parsePoint('0', '-0.5'), { latitude: 0, longitude: -0.5 });
});
test('両欄の不正値と範囲外を拒否', () => {
  for (const s of ['', '  ', 'NaN', '1x', '0xff', 'Infinity', '-Infinity', '9'.repeat(400), '181', '-181']) {
    assert.equal(parsePoint(s, '0'), null);
    assert.equal(parsePoint('0', s), null);
  }
  for (const s of ['90.001', '-90.001']) assert.equal(parsePoint(s, '1'), null);
});
test('設定連打と設定中の解除を拒否', async () => {
  const c = new Controller(new Mock());
  const first = c.run(point);
  const second = c.run(point);
  const clear = c.run('clear');
  assert.equal(await second, undefined);
  assert.equal(await clear, undefined);
  assert.equal((await first)?.state, 'active');
  assert.equal((await c.run('refresh'))?.state, 'active');
});
test('二重解除と切断後の再接続', async () => {
  const c = new Controller(new Mock());
  await c.run(point);
  assert.equal((await c.run('clear'))?.state, 'ready');
  assert.match((await c.run('clear'))!.message, /ありません/);
  assert.equal((await c.run('disconnect'))?.state, 'disconnected');
  assert.equal((await c.run('connect'))?.state, 'ready');
});
test('通信失敗時に詳細を出さず再試行可能', async () => {
  const m = new Mock();
  const c = new Controller(m);
  m.connect = async () => { throw Error('secret'); };
  const status = await c.run(point);
  assert.equal(status?.state, 'unknown');
  assert.doesNotMatch(status!.message, /secret/);
  m.connect = Mock.prototype.connect;
  assert.equal((await c.run(point))?.state, 'active');
  m.clearLocation = async () => { throw Error(); };
  assert.equal((await c.run('clear'))?.state, 'unknown');
});
test('接続不能なら設定を送らない', async () => {
  const m = new Mock();
  m.connect = async () => {};
  assert.equal((await new Controller(m).run(point))?.state, 'disconnected');
});
test('診断は明示操作のみ。接続や位置設定は開始せず復帰時も再実行しない', async () => {
  let calls = 0;
  class Diagnostic extends Mock {
    async diagnose() { calls++; }
  }
  const c = new Controller(new Diagnostic());
  await c.run('refresh');
  assert.equal(calls, 0);
  const first = c.run('diagnose');
  assert.equal(await c.run('diagnose'), undefined);
  assert.equal((await first)?.state, 'disconnected');
  await c.run('refresh');
  assert.equal(calls, 1);
});
test('診断エラーに個別の端末情報を含めず再試行できる', async () => {
  class Diagnostic extends Mock {
    async diagnose() { throw Error('secret'); }
  }
  const c = new Controller(new Diagnostic());
  const failed = await c.run('diagnose');
  assert.doesNotMatch(failed!.message, /secret/);
  assert.equal(failed?.state, 'disconnected');
  assert.equal((await c.run('diagnose'))?.state, 'disconnected');
});

test('USB取込と接続中の削除制限。未取込時には位置命令を送らない', async () => {
  const actions: string[] = [];
  let pairing: 'empty' | 'stored' = 'empty';
  let fingerprint: string | undefined;
  const device = {
    async getStatus() {
      return { state: actions.at(-1) === 'connect' ? 'ready' as const : 'disconnected' as const,
        message: '', pairing, fingerprint };
    },
    async diagnose() { actions.push('diagnose'); },
    async prepareImport() { actions.push('prepare'); fingerprint = 'example'; },
    async finishImport() { actions.push('finish'); fingerprint = undefined; pairing = 'stored'; },
    async removePairing() { actions.push('remove'); pairing = 'empty'; },
    async connect() { actions.push('connect'); },
    async disconnect() { actions.push('disconnect'); },
    async setLocation() { actions.push('set'); },
    async clearLocation() { actions.push('clear'); },
  };
  const c = new Controller(device);
  for (const op of ['finishImport',point,'clear','connect','prepareImport','prepareImport','finishImport',
    'prepareImport','connect','removePairing','diagnose','disconnect','removePairing'] as const)
    await c.run(op);
  assert.deepEqual(actions, ['prepare','finish','connect','disconnect','remove']);
});

test('接続方式は未接続・取込待ちなしのときだけ変更可能', async () => {
  const status: import('../simulator').Status = { state: 'disconnected', message: '', route: 'direct' };
  const c = new Controller({
    getStatus: async () => status,
    selectRoute: async route => { status.route = route; },
    connect: async () => {}, disconnect: async () => {},
  });
  const first = c.run('vpn');
  assert.equal(await c.run('direct'), undefined);
  assert.equal((await first)?.route, 'vpn');
  status.fingerprint = 'pending';
  assert.equal((await c.run('direct'))?.route, 'vpn');
  delete status.fingerprint;
  status.state = 'ready';
  assert.equal((await c.run('direct'))?.route, 'vpn');
  status.state = 'disconnected';
  assert.equal((await c.run('direct'))?.route, 'direct');
});

test('保存済み実機だけに接続後に駅の座標を送り、復帰時は再送しない', async () => {
  const calls: unknown[] = [];
  const status: import('../simulator').Status = { state: 'disconnected', pairing: 'stored', message: '' };
  const c = new Controller({
    getStatus: async () => status,
    connect: async () => { calls.push('connect'); status.state = 'ready'; },
    disconnect: async () => {},
    setLocation: async p => { calls.push(p); status.state = 'active'; },
    clearLocation: async () => { calls.push('clear'); status.state = 'ready'; },
  });
  await c.run({ latitude: NaN, longitude: 0 });
  await c.run({ latitude: 0, longitude: 181 });
  assert.deepEqual(calls, []);
  await c.run(stations.東京駅);
  await c.run('refresh');
  await c.run(stations.大阪駅);
  status.state = 'unknown';
  await c.run(stations.東京駅);
  await c.run('clear');
  assert.deepEqual(calls, ['connect', { latitude: 35.681236, longitude: 139.767125 },
    { latitude: 34.702485, longitude: 135.495951 }, 'clear']);
});

test('復帰時は経路だけ確認し、状態不明でも診断と解除を許可する', async () => {
  const calls: string[] = [];
  const status: import('../simulator').Status = { state: 'active', pairing: 'stored', route: 'vpn', message: '' };
  const c = new Controller({
    getStatus: async () => status,
    connect: async () => { calls.push('connect'); },
    disconnect: async () => {},
    resumeSession: async () => { calls.push('resume'); status.state = 'unknown'; },
    diagnose: async () => { calls.push('diagnose'); throw Error('secret'); },
    clearLocation: async () => { calls.push('clear'); status.state = 'ready'; },
    setLocation: async () => { calls.push('set'); },
  });
  await c.run('resume');
  const failed = await c.run('diagnose');
  assert.equal(failed?.state, 'unknown');
  assert.equal(failed?.route, 'vpn');
  assert.doesNotMatch(failed!.message, /secret/);
  await c.run(stations.東京駅);
  const first = c.run('clear');
  assert.equal(await c.run('clear'), undefined);
  assert.equal((await first)?.state, 'ready');
  assert.deepEqual(calls, ['resume', 'diagnose', 'clear']);
});

test('選択地点は小数6桁で揃え、同一座標のお気に入りを更新する', () => {
  const p = place({ latitude: -12.12345622, longitude: 0 }, '  A  ');
  assert.equal(key(p), '-12.123456, 0.000000');
  assert.equal(p.name, 'A');
  assert.deepEqual(addPlace([p], place(p, 'B'), 100), [{ ...p, name: 'B' }]);
  assert.equal(validPoint({ latitude: NaN, longitude: 0 }), false);
  assert.equal(validPoint({ latitude: -90, longitude: 180 }), true);
});

test('履歴は最新30地点、重複は先頭、記録停止中は変更しない', () => {
  let lib = emptyLibrary;
  for (let i = 0; i < 32; i++) lib = record(lib, place({ latitude: i, longitude: 0 }, ''));
  assert.equal(lib.history.length, 30);
  assert.equal(lib.history.at(-1)?.latitude, 2);
  lib = record(lib, lib.history[5]);
  assert.equal(lib.history.length, 30);
  assert.equal(lib.history[0].latitude, 26);
  const off = { ...lib, recording: false };
  assert.equal(record(off, place(stations.東京駅, '東京駅')), off);
  assert.deepEqual(decodeLibrary(JSON.stringify(off)), off);
});

test('初回と読込不能を区別し、不正な保存内容を拒否する', () => {
  assert.deepEqual(decodeLibrary(''), emptyLibrary);
  for (const data of [null, '{', '{}', JSON.stringify({ ...emptyLibrary, favorites: [null] }),
    JSON.stringify({ ...emptyLibrary, history: [{ name: '', latitude: 0, longitude: 190 }] })])
    assert.throws(() => decodeLibrary(data));
});

test('経過時間はバックグラウンド中の時間を含み、時刻の巻き戻しで負にならない', () => {
  assert.equal(elapsed('1000', 301000), '00:05:00');
  assert.equal(elapsed('1000', 3662000), '01:01:01');
  assert.equal(elapsed('1000', 0), '00:00:00');
});

test('DVT確認は設定中のみで再接続、位置送信、解除を行わない', async () => {
  const calls: string[] = [];
  const status: import('../simulator').Status = { state: 'unknown', pairing: 'stored', message: '' };
  const c = new Controller({
    getStatus: async () => status,
    connect: async () => { calls.push('connect'); },
    disconnect: async () => {},
    checkDVT: async () => { calls.push('probe'); status.health = 'replied'; },
    setLocation: async () => { calls.push('set'); },
    clearLocation: async () => { calls.push('clear'); },
  });
  await c.run('probe');
  status.state = 'active';
  const first = c.run('probe');
  assert.equal(await c.run('probe'), undefined);
  assert.equal((await first)?.health, 'replied');
  assert.deepEqual(calls, ['probe']);
});

test('5分診断の二重開始と位置の再送を拒否し、診断中も解除できる', async () => {
  const calls: string[] = [];
  const status: import('../simulator').Status = { state: 'ready', pairing: 'stored', message: '', trialState: 'idle' };
  const c = new Controller({
    getStatus: async () => status, connect: async () => {}, disconnect: async () => {},
    startTrial: async () => { calls.push('start'); status.trialState = 'running'; },
    stopTrial: async () => { calls.push('stop'); status.trialState = 'idle'; },
    setLocation: async () => { calls.push('set'); },
    clearLocation: async () => { calls.push('clear'); },
    checkDVT: async () => { calls.push('probe'); },
  });
  await c.run('startTrial');
  assert.equal(calls.length, 0);
  status.state = 'active';
  for (const action of ['startTrial', 'startTrial', 'probe', point, 'stopTrial', 'startTrial', 'clear'] as const)
    await c.run(action);
  assert.deepEqual(calls, ['start', 'stop', 'start', 'clear']);
});

test('診断時間を指定し、復帰の手動記録は解除応答後に1回だけ許可する', async () => {
  const calls: (string | number)[] = [];
  const status: import('../simulator').Status = { state: 'active', pairing: 'stored', message: '' };
  const c = new Controller({
    getStatus: async () => status, connect: async () => {}, disconnect: async () => {},
    startTrial: async minutes => { calls.push(minutes); status.trialState = 'running'; },
    stopTrial: async () => { status.trialState = 'idle'; },
    confirmReturn: async () => { calls.push('confirm'); status.confirmedAt = '3000'; },
  });
  for (const action of ['confirmReturn','startLongTrial','startTrial','stopTrial','startTrial','stopTrial'] as const)
    await c.run(action);
  status.state = 'disconnected';
  await c.run('confirmReturn');
  assert.deepEqual(calls, [30, 5]);
  status.clearedAt = '1000';
  await c.run('confirmReturn');
  await c.run('confirmReturn');
  assert.deepEqual(calls, [30, 5, 'confirm']);
});

test('位置設定と維持は一度に開始し、維持中の重複設定を防ぎ、解除は一度で送る', async () => {
  const calls: unknown[] = [];
  const status: import('../simulator').Status = { state: 'ready', pairing: 'stored', message: '' };
  const c = new Controller({
    getStatus: async () => status, connect: async () => {}, disconnect: async () => {},
    setLocation: async () => { calls.push('set'); },
    setTimedLocation: async (p, minutes, clear) => {
      calls.push([p, minutes, clear]);
      status.state = 'active';
      status.trialState = 'running';
      status.trialMode = 'hold';
    },
    startHold: async (minutes, clear) => { calls.push([minutes, clear]); },
    stopTrial: async () => { calls.push('stop'); },
    clearLocation: async () => { calls.push('clear'); },
  });
  const hold = { minutes: 180, autoClear: true } as const;
  await c.run('startHold', hold);
  await c.run(point, hold);
  await c.run(point, hold);
  await c.run('startHold', hold);
  await c.run('stopTrial');
  await c.run('clear');
  assert.deepEqual(calls, [[point, 180, true], 'clear']);
  status.trialState = 'idle';
  await c.run('startHold', { minutes: 60, autoClear: false });
  assert.deepEqual(calls.at(-1), [60, false]);
});

test('維持の未対応時に通常設定へ切り替えず、通常の設定では自動開始しない', async () => {
  const calls: string[] = [];
  const c = new Controller({
    getStatus: async () => ({ state: 'ready', pairing: 'stored', message: '' }),
    connect: async () => {}, disconnect: async () => {},
    setLocation: async () => { calls.push('set'); },
    startHold: async () => { calls.push('hold'); },
  });
  await c.run(point, { minutes: 5, autoClear: true });
  assert.deepEqual(calls, []);
  await c.run(point);
  assert.deepEqual(calls, ['set']);
});

test('経路の点数と速度範囲を検査する', () => {
  const plan = { points: Object.values(stations), mode: 'once' as const, speed: 0.1 };
  assert.ok(validPlan(plan));
  assert.ok(validPlan({ ...plan, speed: 300 }));
  for (const speed of [0, 301, NaN, Infinity]) assert.ok(!validPlan({ ...plan, speed }));
  for (const points of [[], [point], [point, point], [point, { ...point, latitude: NaN }], Array(5001).fill(point).concat(plan.points)])
    assert.ok(!validPlan({ ...plan, points }));
});

test('移動中は重複開始を防ぎ、維持中も一時停止、再開、解除できる', async () => {
  const events: string[] = [];
  let status: Status = { state: 'disconnected', message: '', pairing: 'stored' };
  const controller = new Controller({
    async getStatus() { return status; },
    async connect() { events.push('connect'); status.state = 'ready'; },
    async disconnect() {},
    async startMovement(points, speed, mode, minutes, autoClear) {
      events.push([points.length, speed, mode, minutes, autoClear].join('/'));
      status = { ...status, state: 'active', movement: 'playing', trialState: 'running' };
    },
    async pauseMovement() { status.movement = 'paused'; events.push('pause'); },
    async resumeMovement() { status.movement = 'playing'; events.push('resume'); },
    async clearLocation() { events.push('clear'); },
    async setLocation() { events.push('set'); },
  });
  const plan = { points: Object.values(stations), mode: 'once' as const, speed: 15 };
  await controller.run('startMovement', undefined, { ...plan, speed: 0 });
  assert.deepEqual(events, []);
  await controller.run('startMovement', { minutes: 60, autoClear: true }, plan);
  await controller.run('startMovement', undefined, plan);
  await controller.run('pauseMovement');
  await controller.run(point);
  await controller.run('resumeMovement');
  await controller.run('clear');
  assert.deepEqual(events, ['connect', '2/15/once/60/true', 'pause', 'resume', 'clear']);
});

test('経路の保存形式を復元し、壊れた保存データと同名重複を拒否する', () => {
  const item = { points: Object.values(stations), name: '試験', mode: 'roundTrip', speed: 20 };
  assert.deepEqual(decodeRoutes(''), []);
  assert.deepEqual(decodeRoutes(JSON.stringify([item])), [item]);
  for (const raw of [null, '{', '{}', '[null]', JSON.stringify([item, item]),
    JSON.stringify([{ ...item, mode: 'invalid' }]), JSON.stringify([{ ...item, points: [point] }]),
    JSON.stringify(Array.from({ length: 21 }, (_, i) => ({ ...item, name: String(i) })))])
    assert.throws(() => decodeRoutes(raw));
});

test('距離と到着時刻を方向、往復、ループ、速度に合わせて計算する', () => {
  const path = [{ latitude: 0, longitude: 179.999 }, { latitude: 0, longitude: -179.999 },
    { latitude: 0.001, longitude: -179.999 }];
  const length = routeLength(path, 'once');
  assert.ok(Math.abs(length - 333.585) < 0.01);
  assert.equal(routeLength([...path].reverse(), 'once'), length);
  assert.equal(routeLength(path, 'roundTrip'), length * 2);
  assert.ok(Math.abs(routeLength(path, 'loop') - 582.22) < 0.1);
  const now = new Date(2026, 11, 31, 23, 59, 30).getTime();
  assert.equal(estimate(200, 15, now)?.arrival, '1/1 00:00:18');
  assert.equal(estimate(200, 30, now)?.seconds, 24);
  assert.equal(estimate(200, 0, now), null);
});

test('速度は移動中または一時停止中だけ変更し、再接続しない', async () => {
  const status: Status = { state: 'active', message: '', trialState: 'running', pairing: 'stored' };
  const changes: number[] = [];
  const controller = new Controller({
    async getStatus() { return status; },
    async connect() { assert.fail(); },
    async disconnect() { assert.fail(); },
    async changeSpeed(speed) { changes.push(speed); },
  });
  const plan = { points: Object.values(stations), mode: 'loop' as const, speed: 40 };
  await controller.run('changeSpeed', undefined, plan);
  status.movement = 'playing';
  await controller.run('changeSpeed', undefined, plan);
  await controller.run('changeSpeed', undefined, { ...plan, speed: 301 });
  status.movement = 'paused';
  await controller.run('changeSpeed', undefined, { ...plan, speed: 15 });
  assert.deepEqual(changes, [40, 15]);
});

test('歩行連動は権限確認後に接続し、位置維持中も一時停止・再開・解除できる', async () => {
  const actions: string[] = [];
  const status: Status = { state: 'disconnected', message: '', pairing: 'stored' };
  const controller = new Controller({
    async getStatus() { return status; },
    async connect() { actions.push('connect'); status.state = 'ready'; },
    async disconnect() {},
    async prepareWalking() { actions.push('permission'); return ''; },
    async startWalking(p, minutes, autoClear) {
      assert.deepEqual(p, stations.東京駅);
      actions.push('walk/' + minutes + '/' + autoClear);
      status.state = 'active';
      status.walking = 'playing';
      status.trialState = 'running';
    },
    async pauseWalking() { actions.push('pause'); status.walking = 'paused'; },
    async resumeWalking() { actions.push('resume'); status.walking = 'playing'; },
    async setLocation() { assert.fail(); },
    async clearLocation() { actions.push('clear'); },
  });
  const action = { walkFrom: stations.東京駅 };
  await controller.run(action, { minutes: 5, autoClear: true });
  await controller.run(action);
  await controller.run('pauseWalking');
  await controller.run(stations.大阪駅);
  await controller.run('resumeWalking');
  await controller.run('clear');
  assert.deepEqual(actions, ['permission', 'connect', 'walk/5/true', 'pause', 'resume', 'clear']);
});

test('歩行連動は不正な起点・経路再生中・権限拒否時に位置を送らない', async () => {
  const status: Status = { state: 'disconnected', message: '', pairing: 'stored' };
  let requests = 0;
  const controller = new Controller({
    async getStatus() { return status; },
    async connect() { assert.fail(); },
    async disconnect() {},
    async prepareWalking() { requests++; return '権限なし'; },
    async startWalking() { assert.fail(); },
  });
  await controller.run({ walkFrom: { latitude: NaN, longitude: 0 } });
  status.movement = 'paused';
  await controller.run({ walkFrom: point });
  status.movement = undefined;
  assert.equal((await controller.run({ walkFrom: point }))?.message, '権限なし');
  assert.equal(requests, 1);
});

test('解除未確認時だけ、接続方式とペアリング状態に合った復旧手順を案内する', () => {
  const pending: Status = { state: 'unknown', message: '', route: 'vpn', pairing: 'stored' };
  assert.match(recoveryHint(pending)!, /Clash Mi/);
  assert.doesNotMatch(recoveryHint({ ...pending, route: 'direct' })!, /Clash Mi/);
  assert.match(recoveryHint({ ...pending, pairing: 'unavailable' })!, /ロックを解除/);
  assert.match(recoveryHint({ ...pending, pairing: 'empty' })!, /ペアリング/);
  assert.equal(recoveryHint({ ...pending, state: 'ready' }), undefined);
  assert.equal(recoveryHint({ ...pending, state: 'active' }), undefined);
});

test('ロック解除後の状態再確認では位置を再送せず、明示的な解除だけを実行する', async () => {
  const status: Status = { state: 'unknown', pairing: 'unavailable', route: 'vpn', message: '' };
  let clears = 0;
  const controller = new Controller({
    async getStatus() { return { ...status }; },
    async connect() { assert.fail(); },
    async setLocation() { assert.fail(); },
    async clearLocation() { clears++; status.state = 'ready'; },
    async disconnect() {},
  });
  await controller.run('clear');
  status.pairing = 'stored';
  const refreshed = await controller.run('refresh');
  assert.equal(refreshed?.state, 'unknown');
  assert.equal(refreshed?.pairing, 'stored');
  assert.equal(clears, 0);
  assert.equal((await controller.run('clear'))?.state, 'ready');
  assert.equal(clears, 1);
});

test('以前の設定が有効でも今回の送信成功時だけ履歴の対象にする', async () => {
  const status: Status = { state: 'active', pairing: 'stored', message: '' };
  let accepted = false;
  const controller = new Controller({
    async getStatus() { return status; },
    async connect() { assert.fail(); },
    async disconnect() { assert.fail(); },
    async setLocation() { return accepted; },
    async setTimedLocation() { return accepted; },
  });
  for (const hold of [undefined, { minutes: 5, autoClear: true } as const]) {
    accepted = true;
    assert.equal((await controller.run(point, hold))?.pointSent, true);
    accepted = false;
    assert.equal((await controller.run(point, hold))?.pointSent, undefined);
  }
});

test('アプリ、依存関係、実機表示、USB取込の版が一致する', () => {
  const read = (file: string) => readFileSync(file, 'utf8');
  const { version } = JSON.parse(read('app.json')).expo;
  assert.equal(JSON.parse(read('package.json')).version, version);
  const lock = JSON.parse(read('package-lock.json'));
  assert.equal(lock.version, version);
  assert.equal(lock.packages[''].version, version);
  assert.ok(read('modules/location-session/ios/LocationSession.podspec').includes("s.version = '" + version + "'"));
  assert.ok(read('App.tsx').includes('ペアリング　v' + version + '<'));
  assert.ok(read('scripts/transfer.py').includes('"' + version + '"'));
});
