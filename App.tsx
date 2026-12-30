import { WalkingPanel } from './WalkingPanel';
import { MotionPanel, type MotionService } from './MotionPanel';
import { ProbePanel, type ProbeService } from './ProbePanel';
import { useRoutes, type RouteStorage } from './useRoutes';
import type { Playback } from './routes';
import { MovementPanel } from './MovementPanel';
import { requireOptionalNativeModule } from 'expo';
import { useCallback, useEffect, useRef, useState } from 'react';
import { Alert, AppState, Keyboard, Pressable, SafeAreaView, ScrollView, StatusBar, StyleSheet, Switch, Text, View } from 'react-native';
import { Controller, Mock, elapsed, holdOptions, recoveryHint, type Point, type Plan, type Hold, type HoldMinutes, type Action, type Simulator, type Status } from './simulator';

import { PlacePicker, PlaceList, type Places, type Tab } from './PlacePicker';
import { record, type Place } from './places';
import { usePlaces, type PlaceStorage } from './usePlaces';

const native = requireOptionalNativeModule<Simulator & PlaceStorage & RouteStorage & ProbeService & MotionService>('LocationSession');
const labels = { disconnected: '未接続', ready: '接続済み', active: '設定送信済み', unknown: '状態不明', error: '利用不可' };
const missing: Status = { state: 'error', message: 'Swiftモジュールがありません。実機用ビルドで確認してください。' };

function Button({ title, onPress, disabled, primary = false }: {
  title: string; onPress: () => void; disabled: boolean; primary?: boolean;
}) {
  return <Pressable accessibilityRole="button" disabled={disabled} onPress={onPress}
    style={({ pressed }) => [s.button, primary && s.primary, (disabled || pressed) && { opacity: 0.5 }]}>
    <Text style={[s.action, primary && { color: 'white' }]}>{title}</Text>
  </Pressable>;
}

function Elapsed({ since, label = "送信から" }: { since: string; label?: string }) {
  const [now, setNow] = useState(Date.now);
  useEffect(() => {
    const id = setInterval(() => setNow(Date.now()), 1000);
    return () => clearInterval(id);
  }, []);
  return <Text style={s.clock}>{label} {elapsed(since, now)}</Text>;
}

function Remaining({ seconds }: { seconds: string }) {
  const [left, setLeft] = useState(Number(seconds));
  useEffect(() => {
    setLeft(Number(seconds));
    const timer = setInterval(() => setLeft(n => Math.max(0, n - 1)), 1000);
    return () => clearInterval(timer);
  }, [seconds]);
  return <Text style={s.clock}>{left ? '残り ' + elapsed('0', left * 1000) : '終了処理中'}</Text>;
}

const durationLabel = (n: HoldMinutes) => n < 60 ? n + '分' : (n / 60) + '時間';

const healthLabel = { replied: '応答あり', inconclusive: '応答未確認', closed: '切断検知' };
const times = [
  ['sentAt', '位置設定の送信'], ['backgroundAt', 'バックグラウンド移行'],
  ['foregroundAt', '前面に復帰'], ['checkedAt', 'DVT確認'], ['replyAt', '最後のDVT応答'],
  ['lostAt', '接続を破棄'], ['clearStartedAt', '解除処理の開始'],
  ['clearedAt', '解除の応答'], ['confirmedAt', '復帰確認の記録'],
] as const;

export default function App() {
  const [mock, setMock] = useState(false);
  const places = usePlaces(native);
  const saved = useRoutes(native);
  return <SafeAreaView style={s.page}>
    <StatusBar barStyle="dark-content"/>
    <Panel key={String(mock)} mock={mock} switchMode={() => setMock(!mock)} places={places} saved={saved}/>
  </SafeAreaView>;
}

function Panel({ mock, switchMode, places, saved }: {
  saved: ReturnType<typeof useRoutes>;
  mock: boolean; switchMode: () => void; places: Places;
}) {
  const [walkMode, setWalkMode] = useState(false);
  const [motion, setMotion] = useState(true);
  const [history, showHistory] = useState(false);
  const [details, showDetails] = useState(false);
  const [tab, setTab] = useState<Tab>('地図');
  const [points, setPoints] = useState<Point[]>([]);
  const [mode, setMode] = useState<Playback>('once');
  const [speed, setSpeed] = useState("4.8");
  const [selected, choose] = useState<Place | null>(null);
  const [controller] = useState(() => mock ? new Controller(new Mock()) : native && new Controller(native));
  const [status, update] = useState<Status>(controller ? { state: 'disconnected', message: '確認中' } : missing);
  const [operation, setOperation] = useState<Action | null>(null);
  const [stage, setStage] = useState('');
  const [seconds, setSeconds] = useState(0);
  const [minutes, setMinutes] = useState<HoldMinutes>(5);
  const [autoStart, setAutoStart] = useState(false);
  const [autoClear, setAutoClear] = useState(false);
  const [keepAwake, setKeepAwake] = useState(false);
  const [foreground, setForeground] = useState(AppState.currentState === 'active');
  const actionID = useRef(0);
  const resumePending = useRef(false);
  const busy = operation !== null;
  const run = useCallback(async (action: Action, hold?: Hold, plan?: Plan) => {
    if (!controller) return;
    if (controller.busy) {
      if (action === 'resume') resumePending.current = true;
      return;
    }
    actionID.current++;
    setOperation(action);
    setSeconds(0);
    setStage(action === 'clear' ? '解除の準備中' : action === 'diagnose' ? 'Bonjour・TCP診断中' : '状態を確認中');
    const started = Date.now();
    const timer = setInterval(() => setSeconds(Math.floor((Date.now() - started) / 1000)), 1000);
    try {
      let result = await controller.run(action, hold, plan);
      const sent = result?.pointSent === true;
      if (resumePending.current) {
        resumePending.current = false;
        result = await controller.run('resume') ?? result;
      }
      if (result) update(result);
      return sent;
    } finally {
      clearInterval(timer);
      setOperation(null);
    }
  }, [controller]);

  useEffect(() => {
    const progress = !mock ? native?.addListener?.('onProgress', event => setStage(event.stage)) : undefined;
    void run('refresh');
    const sub = AppState.addEventListener('change', state => {
      setForeground(state === 'active');
      if (state === 'active') void run('resume');
    });
    return () => { sub.remove(); progress?.remove(); };
  }, [mock, run]);

  const moving = !!status.movement || !!status.walking;
  const testing = status.trialState === 'waiting' || status.trialState === 'running';
  useEffect(() => {
    if ((!testing && !moving) || !foreground || !controller) return;
    let mounted = true;
    let polling = false;
    const id = setInterval(async () => {
      if (controller.busy || polling || !native) return;
      const current = actionID.current;
      polling = true;
      try {
        const result = await native.getStatus();
        if (mounted && current === actionID.current) update(result);
      } catch {
        // The next poll or a manual refresh can restore the current status.
      } finally {
        polling = false;
      }
    }, moving ? 750 : 2000);
    return () => { mounted = false; clearInterval(id); };
  }, [testing, moving, foreground, controller]);
  const holding = testing && status.trialMode === 'hold';
  const monitoring = !mock && foreground && status.state === 'active';
  useEffect(() => {
    if (!monitoring || !keepAwake || !native?.setAwake) return;
    void native.setAwake(true).catch(() => {
      setKeepAwake(false);
      Alert.alert('自動ロック防止を有効にできませんでした');
    });
    return () => { void native?.setAwake?.(false).catch(() => {}); };
  }, [monitoring, keepAwake]);
  useEffect(() => {
    if (!monitoring || testing || status.health === 'inconclusive') return;
    const id = setInterval(() => {
      if (AppState.currentState === 'active') void run('probe');
    }, 60000);
    return () => clearInterval(id);
  }, [monitoring, testing, run, status.health, status.sentAt]);

  const feedback = busy && !mock
    ? stage + '（' + seconds + '秒）' + (seconds >= 120 ? ' 応答が遅れています。再起動後に状態を確認してください。' : '')
    : status.message;
  const blocked = busy || !controller || status.state === 'error';
  const disconnected = status.state === 'disconnected';
  const recovery = status.state === 'unknown';
  const hint = mock ? undefined : recoveryHint(status);
  const diagnosticsOpen = details || (testing && !holding);
  const routeBlocked = busy || (!disconnected && !recovery) || !!status.fingerprint;
  const unavailable = blocked || (!mock && (status.pairing !== 'stored' || !!status.fingerprint));
  const cannotSet = moving || testing || unavailable || (!mock && recovery);
  async function move(item: Place) {
    Keyboard.dismiss();
    if (cannotSet) return;
    const sent = await run({ latitude: item.latitude, longitude: item.longitude },
      autoStart && !mock ? { minutes, autoClear } : undefined);
    if (sent && !mock) places.change(old => record(old, item));
  }
  function removePairing() {
    Alert.alert('ペアリング情報を削除しますか？', 'このアプリから削除します。PC側の記録とiPhone側の信頼設定は残ります。', [
      { text: 'キャンセル', style: 'cancel' },
      { text: '削除', style: 'destructive', onPress: () => run('removePairing') },
    ]);
  }
  const clearSince = status.clearStartedAt ?? status.clearedAt;
  const awaitingReturn = !mock && status.clearedAt && !status.confirmedAt &&
    (disconnected || status.state === 'ready');
  const clearTitle = operation === 'clear' ? '解除処理中…' : recovery && !mock ? '再接続して解除' : holding || moving ? '停止・解除' : '解除';
  return <>
    <View style={s.banner}>
      <View style={s.row}>
        <View style={{ flex: 1 }}>
          <Text style={s.title}>Location</Text>
          {testing && status.remainingSeconds != null
            ? <Remaining seconds={status.remainingSeconds}/>
            : status.sentAt && !status.clearedAt && <Elapsed since={status.sentAt}/>}
          <Text style={s.label}>{mock ? 'モック' : status.route === 'vpn' ? '実機・外部VPN' : '実機・直接'}　{busy ? '処理中' : labels[status.state]}</Text>
        </View>
        <Pressable accessibilityRole="button" disabled={unavailable} onPress={() => { Keyboard.dismiss(); void run('clear'); }}
          style={[s.clear, unavailable && { opacity: 0.45 }]}>
          <Text style={s.clearLabel}>{clearTitle}</Text>
        </Pressable>
      </View>
      {!!status.walking && tab !== '移動' && <Text style={s.label}>歩行連動　{status.walking === 'paused' ? '一時停止中' : status.walkNote}　{status.walkSteps}歩</Text>}
      {testing && <Text style={s.label}>{status.trialState === 'waiting' ? '開始待ち' : holding ? '位置維持中' : '診断中'}　{status.trialEnding}</Text>}
      {!testing && !!status.trial && status.state === 'active' &&
        <Text style={s.notice} numberOfLines={3}>{status.trial}</Text>}
      {hint && <View style={s.confirm}>
        <Text accessibilityLiveRegion="polite" style={s.notice}>位置解除は未確認です。{hint}</Text>
        <View style={s.row}>
          <Button title="状態を再確認" disabled={busy || !controller} onPress={() => run('refresh')}/>
          {tab !== '接続' && <Button title="接続を確認" disabled={busy} onPress={() => setTab('接続')}/>}
        </View>
      </View>}
      {awaitingReturn && clearSince && <View style={s.confirm}>
        <Elapsed since={clearSince} label="マップで復帰を確認してください　解除から"/>
        <View style={s.row}>
          <Button title="実位置への復帰を確認した" primary disabled={busy} onPress={() => run('confirmReturn')}/>
        </View>
      </View>}
      {tab === '接続' && status.confirmedAt && clearSince && <Text style={s.clock}>
        解除から手動確認まで {elapsed(clearSince, Number(status.confirmedAt))}
      </Text>}
      {status.health && status.state === 'active' && (tab === '接続' || status.health !== 'replied') &&
        <Text style={s.label}>DVT　{healthLabel[status.health]}・位置の維持は未確認</Text>}
      {(busy || tab !== '接続') &&
        <Text style={s.notice} accessibilityLiveRegion="polite" numberOfLines={2}>{feedback}</Text>}
      <View style={s.row}>
        {(['地図', '移動', '地点', '診断', '接続'] as const).filter(name => !mock || name !== '診断').map(name =>
          <Pressable accessibilityRole="tab" accessibilityState={{ selected: tab === name }} key={name}
            onPress={() => { Keyboard.dismiss(); setTab(name); }} style={[s.tab, tab === name && s.primary]}>
            <Text numberOfLines={1} adjustsFontSizeToFit style={[s.tabText, tab === name && { color: 'white' }]}>{name}</Text>
          </Pressable>)}
      </View>
      {places.error && <Text style={s.notice}>保存データを読み込めません。ロック解除後にアプリを開き直してください。</Text>}
    </View>
    {tab === '診断' && status.walking && <Text style={s.notice}>センサー診断は歩行連動を解除してから開始してください。</Text>}
    {tab === '診断' && !status.walking && !mock && native && <>
      <View style={[s.row, { paddingHorizontal: 14, paddingTop: 10 }]}>
        <Button title="モーション" primary={motion} disabled={busy} onPress={() => setMotion(true)}/>
        <Button title="位置比較" primary={!motion} disabled={busy} onPress={() => setMotion(false)}/>
      </View>
      {motion ? <MotionPanel service={native} status={status} busy={busy} disabled={cannotSet}
        foreground={foreground} setStation={point => run(point, { minutes: 5, autoClear: true })}/>
        : <ProbePanel service={native} status={status} busy={busy}
          disabled={cannotSet} send={point => run(point)}/>}
    </>}
    {tab === '移動' && !mock && <View style={[s.row, { paddingHorizontal: 14, paddingTop: 10 }]}>
      <Button title="ルート" primary={!walkMode} disabled={busy || moving} onPress={() => setWalkMode(false)}/>
      <Button title="歩行連動" primary={walkMode} disabled={busy || moving} onPress={() => setWalkMode(true)}/>
    </View>}
    {tab === '移動' && walkMode && native && !mock && <WalkingPanel service={native} status={status} busy={busy}
      disabled={cannotSet || status.state === 'active'} selected={selected}
      hold={autoStart ? { minutes, autoClear } : undefined}
      start={walkFrom => run({ walkFrom }, autoStart ? { minutes, autoClear } : undefined)}
      toggle={() => run(status.walking === 'playing' ? 'pauseWalking' : 'resumeWalking')}/>}
    {tab === '移動' && !walkMode && <MovementPanel service={mock ? null : native} status={status} busy={busy}
      saved={saved} mode={mode} setMode={setMode} apply={plan => run('changeSpeed', undefined, plan)}
      disabled={cannotSet} points={points} change={setPoints} speed={speed} setSpeed={setSpeed}
      selected={selected} toggle={() => run(status.movement === 'paused' ? 'resumeMovement' : 'pauseMovement')}
      hold={autoStart ? { minutes, autoClear } : undefined}
      start={plan => run('startMovement', autoStart ? { minutes, autoClear } : undefined, plan)}/>}
    {tab === '地図' && <ScrollView keyboardShouldPersistTaps="handled" automaticallyAdjustKeyboardInsets contentContainerStyle={s.body}>
      {!mock && !recovery && status.pairing !== 'stored' &&
        <Pressable onPress={() => setTab('接続')}><Text style={s.action}>接続・ペアリングを確認する ›</Text></Pressable>}
      <Text style={s.notice}>{mock ? 'モック・端末の現在地は変わりません' : '他のアプリにも影響します。使用後は解除してください。'}</Text>
      {autoStart && !mock && !testing &&
        <Text style={s.label}>設定と同時に{durationLabel(minutes)}維持・{autoClear ? '終了時に解除' : '手動解除'}</Text>}
      <PlacePicker selected={selected} choose={choose} places={places} move={move} disabled={cannotSet} busy={busy}/>
    </ScrollView>}
    {tab === '地点' && <>
      <View style={[s.row, { paddingHorizontal: 14, paddingTop: 10 }]}>
        <Button title="お気に入り" primary={!history} disabled={false} onPress={() => showHistory(false)}/>
        <Button title="履歴" primary={history} disabled={false} onPress={() => showHistory(true)}/>
      </View>
      <PlaceList key={String(history)} places={places} history={history}
        choose={item => { choose(item); setTab('地図'); }}/>
    </>}
    {tab === '接続' && <ScrollView keyboardShouldPersistTaps="handled" contentContainerStyle={s.body}>
      <View style={s.row}>
        <Button title="実機" primary={!mock} disabled={busy} onPress={() => mock && switchMode()}/>
        <Button title="モック" primary={mock} disabled={busy || (!mock && (!!status.fingerprint || (!disconnected && status.state !== 'error')))} onPress={() => !mock && switchMode()}/>
      </View>
      <Text style={s.notice}>{mock ? 'モック・端末の現在地は変わりません' : '実機の位置を変更します。他のアプリにも影響するため、使用後は必ず解除してください。'}</Text>
      <View style={s.card}>
        <Text style={s.label}>{mock ? '接続状態' : '認証セッション'}　{busy ? '処理中…' : labels[status.state]}</Text>
        <Text style={s.result} accessibilityLiveRegion="polite">{feedback}</Text>
        {!mock && <>
          <Text style={s.result}>設定中はWi-FiとVPNの状態を維持し、マップの現在地で反映と解除を確認してください。</Text>
          {status.state === 'active' || recovery ? null : status.state === 'ready'
            ? <Button title="切断" disabled={busy} onPress={() => run('disconnect')}/>
            : <Button title="認証してDVTに接続" primary disabled={busy || !disconnected || status.pairing !== 'stored'} onPress={() => run('connect')}/>}
          <Button title="Bonjour・TCP診断" disabled={!native || routeBlocked} onPress={() => run('diagnose')}/>
        </>}
        <View style={s.row}>
          <Button title={mock ? "再確認" : "状態を再表示"} disabled={busy || !controller} onPress={() => run('refresh')}/>
          {mock && <Button title="接続" disabled={busy || !controller} onPress={() => run('connect')}/>}
          {mock && <Button title="切断" disabled={blocked || status.state === 'disconnected'} onPress={() => run('disconnect')}/>}
        </View>
      </View>
      {!mock && native && <View style={s.card}>
        <Text style={s.label}>位置維持　iOS 26以降</Text>
        <View style={s.row}>
          {holdOptions.map(n => <Button key={n} title={durationLabel(n)} disabled={busy || testing}
            primary={minutes === n} onPress={() => setMinutes(n)}/>)}
        </View>
        <View style={[s.row, { alignItems: 'center' }]}>
          <Text style={[s.result, { flex: 1 }]}>位置設定と同時に開始</Text>
          <Switch accessibilityLabel="位置設定と同時に開始" disabled={busy || testing} value={autoStart} onValueChange={setAutoStart}/>
        </View>
        <View style={[s.row, { alignItems: 'center' }]}>
          <Text style={[s.result, { flex: 1 }]}>時間終了時に自動解除</Text>
          <Switch accessibilityLabel="時間終了時に自動解除" disabled={busy || testing} value={autoClear} onValueChange={setAutoClear}/>
        </View>
        {holding ? <Text style={s.result}>{status.trial}</Text> :
          <Button title="設定中の位置を維持" primary disabled={moving || busy || !monitoring || testing}
            onPress={() => run('startHold', { minutes, autoClear })}/>}
        <Text style={s.notice}>開始後に「位置維持中」を確認してください。iOSによる中断や接続切れで自動解除できない場合があります。マップで復帰を確認してください。</Text>
      </View>}
      {!mock && status.route && <View style={s.card}>
        <Text style={s.label}>接続方式</Text>
        <View style={s.row}>
          <Button title="直接" primary={status.route === 'direct'} disabled={routeBlocked} onPress={() => run('direct')}/>
          <Button title="外部VPN" primary={status.route === 'vpn'} disabled={routeBlocked} onPress={() => run('vpn')}/>
        </View>
        <Text style={s.result}>{status.route === 'vpn'
          ? 'Clash Mi等で10.7.0.1のループバック設定を開始してください。通常のVPNは対象外です。'
          : 'この端末のIPv4、IPv6の順に試します。'}</Text>
      </View>}
      {!mock && native && <Pressable accessibilityRole="button" accessibilityState={{ expanded: diagnosticsOpen }}
        disabled={testing && !holding} style={s.disclosure} onPress={() => showDetails(!details)}>
        <Text style={s.action}>詳細診断・継続性テスト　{diagnosticsOpen ? '−' : '＋'}</Text>
      </Pressable>}
      {diagnosticsOpen && <>
      {!mock && native && !holding && <View style={s.card}>
        <Text style={s.label}>バックグラウンド診断</Text>
        <Text style={s.result}>{!monitoring && !testing
          ? '実機で位置を設定すると診断を開始できます。'
          : '「測定中」が出たらマップへ移動してください。15秒ごとにDVT応答を確認します。'}</Text>
        <View style={s.row}>
          {testing ? <Button title="診断を中止" disabled={busy} onPress={() => run('stopTrial')}/> : <>
            <Button title="5分診断を開始" primary disabled={moving || busy || !monitoring} onPress={() => run('startTrial')}/>
            <Button title="30分診断を開始" primary disabled={moving || busy || !monitoring} onPress={() => run('startLongTrial')}/>
          </>}
        </View>
        {!!status.trial && <Text style={s.result} accessibilityLiveRegion="polite">{status.trial}</Text>}
        <Text style={s.notice}>iOS 26以降。診断の完了・中止後も位置は自動解除されません。最後に「解除」を押してください。</Text>
      </View>}
      {!mock && native && <View style={s.card}>
        <Text style={s.label}>継続性テスト</Text>
        <View style={[s.row, { alignItems: 'center' }]}>
          <Text style={[s.result, { flex: 1 }]}>設定中の自動ロックを防ぐ</Text>
          <Switch accessibilityLabel="設定中の自動ロックを防ぐ" value={keepAwake} onValueChange={setKeepAwake}/>
        </View>
        <Text style={s.notice}>前面表示中のみ有効です。手動ロックは可能です。試験後はオフにしてください。</Text>
        <Button title="DVT応答を確認" disabled={busy || !monitoring || testing} onPress={() => run('probe')}/>
        <Text style={s.result}>通常は設定中に前面で約1分ごとと復帰時に確認します。DVT応答だけでは位置の維持を判断できません。</Text>
        {status.health && <Text style={s.label}>直近のDVT確認　{healthLabel[status.health]}</Text>}
        {times.map(([field, title]) => status[field] &&
          <Text key={field} style={s.result}>{title}　{new Date(Number(status[field])).toLocaleString('ja-JP')}</Text>)}
        {times.some(([field]) => status[field]) &&
          <Button title="診断時刻を消去" disabled={busy || status.state === 'active' || recovery} onPress={() => run('resetTimeline')}/>}
      </View>}
      </>}
      {!mock && <View style={s.card}>
        <Text style={s.label}>ペアリング　v1.0.0</Text>
        {status.pairing === 'stored' ? <>
          <Text style={s.result}>このiPhoneのKeychainに保存済み</Text>
          <Button title="ペアリング情報を削除" disabled={busy || !disconnected} onPress={removePairing}/>
        </> : status.fingerprint ? <>
          <Text style={s.result}>PCに入力する照合コード</Text>
          <Text style={s.code}>{status.fingerprint}</Text>
          <View style={s.row}>
            <Button title="転送後に取込" primary disabled={busy} onPress={() => run('finishImport')}/>
            <Button title="中止" disabled={busy} onPress={() => run('cancelImport')}/>
          </View>
        </> : <>
          <Text style={s.result}>{status.pairing === 'unavailable'
            ? 'Keychainが利用できません。ロックと署名を確認してください。'
            : '初回はPCとUSBで接続して準備します。転送には専用のスクリプトを使います。'}</Text>
          <Button title="USB取込を準備" primary disabled={busy || !disconnected || status.pairing !== 'empty'} onPress={() => run('prepareImport')}/>
        </>}
      </View>}
      {!mock && (status.directResult || status.vpnResult) && <View style={s.card}>
          <Text style={s.label}>前回の結果（今回の起動中）</Text>
          <Text style={s.result}>直接　{status.directResult ?? '未実施'}</Text>
          <Text style={s.result}>外部VPN　{status.vpnResult ?? '未実施'}</Text>
      </View>}
    </ScrollView>}
  </>;
}

const s = StyleSheet.create({
  code: { fontSize: 22, fontWeight: '700', color: '#095dcc', letterSpacing: 2 },
  page: { flex: 1, backgroundColor: '#f2f4f8' },
  body: { padding: 14, gap: 10, maxWidth: 580, width: '100%', alignSelf: 'center' },
  confirm: { backgroundColor: "#eef5ff", borderRadius: 12, padding: 10, gap: 6 },
  clock: { fontSize: 14, fontWeight: '600', color: '#095dcc', fontVariant: ['tabular-nums'] },
  banner: { backgroundColor: 'white', paddingHorizontal: 16, paddingVertical: 10, gap: 9 },
  title: { fontWeight: '800', fontSize: 24, color: '#122338', marginBottom: 3 },
  clear: { minWidth: 84, minHeight: 48, borderRadius: 14, paddingHorizontal: 12, backgroundColor: '#b23730', alignItems: 'center', justifyContent: 'center' },
  clearLabel: { color: 'white', fontWeight: '700', fontSize: 16 },
  disclosure: { padding: 14, backgroundColor: 'white', borderRadius: 14 },
  tab: { flex: 1, minHeight: 44, backgroundColor: '#edf2f9', borderRadius: 11, alignItems: 'center', justifyContent: 'center' },
  tabText: { fontSize: 14, fontWeight: '600', color: '#26496c' },
  card: { backgroundColor: 'white', padding: 18, borderRadius: 20, gap: 12 },
  row: { flexDirection: 'row', gap: 8 },
  label: { color: '#344963', fontWeight: '600', fontSize: 15 },
  notice: { color: '#854600', lineHeight: 21 },
  result: { color: '#253950', lineHeight: 23, fontSize: 16 },
  button: { flex: 1, backgroundColor: '#e1edff', minHeight: 46, justifyContent: 'center', alignItems: 'center', borderRadius: 12 },
  primary: { backgroundColor: '#095dcc' },
  action: { fontWeight: '600', color: '#064ba6', fontSize: 16 },
});
