import { useEffect, useRef, useState } from 'react';
import { Alert, AppState, Pressable, ScrollView, StyleSheet, Text, View } from 'react-native';
import { stations, type Point, type Status } from './simulator';

type Station = keyof typeof stations;
type Metrics = Record<string, string>;
type Report = Partial<Record<'before' | 'during' | 'after' | 'info', Metrics>>;
export interface ProbeService {
  startProbe(target: Point): Promise<boolean>;
  readProbe(): Promise<Report>;
  stopProbe(): Promise<void>;
}

function meters(value?: string) {
  return value == null ? '—' : Math.round(Number(value)) + ' m';
}

function Reading({ title, data, target, now }: {
  title: string; data?: Metrics; target: Station; now: number;
}) {
  if (!data) return <View style={s.card}><Text style={s.title}>{title}　未取得</Text></View>;
  const at = new Date(Number(data.time));
  const age = Math.max(0, Math.floor((now - at.getTime()) / 1000));
  return <View style={s.card}>
    <Text style={s.title}>{title}　{data.count}件</Text>
    <Text style={s.text}>最終取得 {at.toLocaleTimeString('ja-JP')}（{age}秒前）</Text>
    <Text style={s.text}>{target}まで {meters(data.target)}　設定前から {meters(data.baseline)}</Text>
    <Text style={s.text}>駅までの距離範囲　{meters(data.min)} 〜 {meters(data.max)}</Text>
    <Text style={s.text}>この段階の初回から最大 {meters(data.shift)} 移動</Text>
    <Text style={s.text}>模擬判定　{data.source}　（真 {data.yes}・偽 {data.no}・不明 {data.unknown}）</Text>
    <Text style={s.text}>水平精度 ±{meters(data.accuracy)}　速度 {data.speed ? (Number(data.speed) * 3.6).toFixed(1) + ' km/h' : '不明'}
      {'　'}進行方位 {data.course ? Number(data.course).toFixed(1) + '°' : '不明'}</Text>
  </View>;
}

export function ProbePanel({ service, busy, disabled, status, send }: {
  service: ProbeService; busy: boolean; disabled: boolean; status: Status; send: (point: Point) => void;
}) {
  const [target, choose] = useState<Station>('東京駅');
  const [running, setRunning] = useState(false);
  const [notice, setNotice] = useState('');
  const [report, update] = useState<Report>({});
  const [now, tick] = useState(Date.now);
  const previousClear = useRef(status.clearedAt);
  const active = status.state === 'active';
  const cleared = running && !!status.clearedAt && status.clearedAt !== previousClear.current;
  const ready = status.state === 'ready' || status.state === 'disconnected';

  useEffect(() => {
    if (!running) return;
    let mounted = true;
    let timer: ReturnType<typeof setTimeout>;
    function finish(reason: string) {
      setNotice(reason);
      setRunning(false);
      update({});
    }
    async function poll() {
      try {
        const result = await service.readProbe();
        if (!mounted) return;
        if (!result.info) return finish('測定を終了しました。');
        if (result.info.state === 'denied') return finish('位置情報が許可されていません。設定でLocationに使用中のアクセスを許可してください。');
        update(result);
        tick(Date.now());
        timer = setTimeout(poll, 1000);
      } catch {
        if (mounted) finish('測定できませんでした。');
      }
    }
    const listener = AppState.addEventListener('change', state => {
      if (state === 'background') finish('背景に移ったため測定を終了しました。');
    });
    service.startProbe(stations[target]).then(ok => {
      if (!mounted) return;
      if (ok) void poll();
      else finish('前面で再度開始してください。');
    }).catch(() => { if (mounted) finish('測定を開始できませんでした。'); });
    return () => {
      mounted = false;
      clearTimeout(timer);
      listener.remove();
      void service.stopProbe().catch(() => {});
    };
  }, [running, service, target]);

  const fresh = report.before && now - Number(report.before.time) <= 10000;
  const current = cleared ? report.after : active ? report.during : report.before;
  const info = report.info;
  const canSend = ready && !cleared && !disabled && fresh && info?.state === 'running' &&
    report.before?.source !== 'true';
  const cards = cleared ? ['after', 'during', 'before'] as const :
    active ? ['during', 'before'] as const : ['before'] as const;
  const titles = { before: '設定前', during: '設定中', after: '解除後' };
  return <ScrollView contentContainerStyle={s.body}>
    <View style={s.card}>
      <Text style={s.title}>現在地オフセットの検証</Text>
      <Text style={s.text}>前面でCore Locationの更新を比較します。測定座標は保存・送信しません。模擬判定が偽でも実位置とは限りません。</Text>
      {!running ? <>
        <Text style={s.text}>実位置から遠い駅を選んでください。測定開始だけでは位置は変わりません。</Text>
        <View style={s.row}>
          {(Object.keys(stations) as Station[]).map(name => <Pressable key={name} accessibilityRole="button"
            accessibilityState={{ selected: target === name }} onPress={() => choose(name)}
            style={[s.choice, target === name && s.blue]}>
            <Text style={target === name ? s.white : s.title}>{name}</Text>
          </Pressable>)}
        </View>
        <Pressable accessibilityRole="button" disabled={!ready || busy} style={[s.blue, (!ready || busy) && s.dim]}
          onPress={() => { previousClear.current = status.clearedAt; setNotice(''); setRunning(true); }}>
          <Text style={s.white}>測定を開始</Text>
        </Pressable>
        {!ready && <Text style={s.warn}>先に画面上部で位置を解除し、実位置への復帰を確認してください。</Text>}
        {!!notice && <Text style={s.warn}>{notice}</Text>}
      </> : <>
        <Text style={s.title}>{target}と比較　{!info || info.state === 'permission' ? '許可待ち' :
          info.state === 'unavailable' ? '測位を再試行中' : '測定中'}</Text>
        {info?.precision === 'reduced' && <Text style={s.warn}>概算位置です。短距離の比較には「正確な位置情報」をオンにしてください。</Text>}
        {(!current || now - Number(current.time) > 10000) && <Text style={s.warn}>新しい測位結果を待っています。</Text>}
        {active ? <Text style={s.text}>安全な場所で20〜30m歩き、設定中の距離と件数を確認してください。次に上部の「解除」を押します。</Text>
          : cleared ? <Text style={s.text}>解除後、設定前の地点との距離が戻るか確認してください。</Text>
          : ready ? <>
            <Pressable accessibilityRole="button" disabled={!canSend} style={[s.blue, !canSend && s.dim]}
              onPress={() => Alert.alert(target + 'に位置を設定しますか？', '他のアプリにも影響します。時間指定は使いません。最後に画面上部で解除してください。', [
                { text: '戻る', style: 'cancel' }, { text: '設定', onPress: () => send(stations[target]) },
              ])}><Text style={s.white}>{target}に設定して比較</Text></Pressable>
            {disabled && !busy && <Text style={s.warn}>「接続」でペアリングと接続状態を確認してください。</Text>}
            {report.before?.source === 'true' && <Text style={s.warn}>設定前から模擬判定が真です。実位置に戻ってから測定し直してください。</Text>}
          </> : <Text style={s.warn}>接続状態を確認し、位置を解除してください。</Text>}
        <Pressable accessibilityRole="button" disabled={busy} style={s.choice}
          onPress={() => { setRunning(false); update({}); }}>
          <Text style={s.title}>測定終了・結果を消去</Text>
        </Pressable>
      </>}
      <Text style={s.warn}>タブ移動・背景移行・測定終了で結果を消去します。模擬位置は別途「解除」が必要です。</Text>
    </View>
    {running && cards.map(key => <Reading key={key} title={titles[key]} data={report[key]} target={target} now={now}/>)}
  </ScrollView>;
}

const s = StyleSheet.create({
  body: { padding: 14, gap: 12, maxWidth: 580, width: '100%', alignSelf: 'center' },
  card: { gap: 9, padding: 16, borderRadius: 18, backgroundColor: 'white' },
  row: { flexDirection: 'row', gap: 10 },
  text: { fontSize: 15, lineHeight: 22, color: '#283c54', fontVariant: ['tabular-nums'] },
  title: { color: '#17487c', fontSize: 16, fontWeight: '700' },
  choice: { flexGrow: 1, alignItems: 'center', justifyContent: 'center', backgroundColor: '#e1edff', minHeight: 46, borderRadius: 12 },
  blue: { backgroundColor: '#095dcc', alignItems: 'center', justifyContent: 'center', minHeight: 46, borderRadius: 12 },
  white: { color: 'white', fontWeight: '700', fontSize: 16 },
  dim: { opacity: 0.45 },
  warn: { color: '#854600', lineHeight: 21 },
});
