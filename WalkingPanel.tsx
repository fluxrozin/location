import { useEffect, useRef, useState } from 'react';
import { Alert, Pressable, ScrollView, StyleSheet, Text, View } from 'react-native';
import { MapView } from './PlacePicker';
import { key, place, validPoint, type Place } from './places';
import { stations, type Hold, type Point, type Simulator, type Status } from './simulator';

function Button({ label, press, disabled, primary }: {
  label: string; press: () => void; disabled?: boolean; primary?: boolean;
}) {
  return <Pressable accessibilityRole="button" disabled={disabled} onPress={press}
    style={[s.button, primary && s.blue, disabled && { opacity: 0.45 }]}>
    <Text style={[s.title, primary && { color: 'white' }]}>{label}</Text>
  </Pressable>;
}

type Props = {
  service: Simulator; status: Status; busy: boolean; disabled: boolean; selected: Place | null;
  hold?: Hold; start: (point: Point) => void; toggle: () => void;
};

export function WalkingPanel({ service, status, busy, disabled, selected, hold, start, toggle }: Props) {
  const [origin, select] = useState<Place | null>(selected);
  const [focus, center] = useState(true);
  const [loading, load] = useState(false);
  const mounted = useRef(false);
  const paused = status.walking === 'paused';
  const marker = status.walking ? { latitude: Number(status.moveLat), longitude: Number(status.moveLon) } : origin;
  const locked = busy || loading;
  useEffect(() => {
    mounted.current = true;
    return () => {
      mounted.current = false;
      void service.cancelWalkOrigin?.().catch(() => {});
    };
  }, [service]);

  function choose(point: Point, name: string, focus = true) {
    if (locked || status.walking || !validPoint(point)) return;
    select(place(point, name));
    center(focus);
  }

  async function current() {
    load(true);
    try {
      const p = await service.walkOrigin?.();
      if (!p || p.latitude == null || p.longitude == null) throw Error();
      if (mounted.current) choose({ latitude: p.latitude, longitude: p.longitude }, '開始前の現在地');
    } catch {
      if (mounted.current) Alert.alert('現在地を確認できません', '正確な位置情報の許可と模擬位置の解除を確認するか、地図を長押ししてください。');
    } finally { if (mounted.current) load(false); }
  }

  function confirm() {
    if (!origin || disabled || locked) return;
    const { latitude, longitude } = origin;
    Alert.alert('歩行連動を開始しますか？', origin.name + 'を起点に端末の模擬位置を更新します。他のアプリにも影響します。終了後は解除してください。', [
      { text: '戻る', style: 'cancel' }, { text: '開始', onPress: () => start({ latitude, longitude }) },
    ]);
  }

  return <ScrollView contentContainerStyle={s.body}>
    {status.walking && <View style={s.card}>
      <Text style={s.title}>{paused ? '一時停止中' : '歩行連動中'}　{status.walkSteps} 歩　反映 {Number(status.walkMeters).toFixed(1)} m</Text>
      <Text style={s.text}>{status.walkHeading == null ? '方位未取得' :
        '磁北基準 ' + Number(status.walkHeading).toFixed(1) + '°　精度 ±' + Number(status.walkAccuracy).toFixed(0) + '°'}</Text>
      <Text style={s.text}>{status.walkNote}</Text>
      <Button label={paused ? '再開' : '一時停止'} press={toggle} disabled={busy} primary/>
      <Text style={s.warn}>一時停止中も設定位置は残り、維持時間は進みます。終了は上部の「停止・解除」。</Text>
    </View>}
    {MapView && <MapView style={s.map}
      target={marker ? { latitude: marker.latitude, longitude: marker.longitude,
        focus: status.walking ? 2 : Number(focus) } : {}}
      onPick={event => choose(event.nativeEvent, '地図上の地点', false)}/>}
    {marker && <Text style={s.title}>{status.walking ? '送信地点' : origin?.name}　{key(marker)}</Text>}
    {!status.walking && <>
      <Text style={s.text}>地図を長押しするか、起点を選んでください。現在地は開始前に一度だけ取得します。</Text>
      <View style={s.row}>
        {Object.entries(stations).map(([name, p]) =>
          <Button key={name} label={name} disabled={locked} press={() => choose(p, name)}/>)}
        <Button label={loading ? '取得中…' : '現在地'} press={current}
          disabled={locked || !['ready', 'disconnected'].includes(status.state)}/>
      </View>
      {selected && <Button label="地図タブの選択地点を使う" press={() => choose(selected, selected.name)} disabled={locked}/>}
      <Text style={s.title}>{hold ? hold.minutes + '分維持・' + (hold.autoClear ? '終了時に自動解除' : '手動解除') :
        '前面のみ・手動解除'}</Text>
      <Text style={s.text}>ロック中も使う場合は「接続」で「位置設定と同時に開始」をオンにし、開始後に「位置維持中」を確認してください。</Text>
      {disabled && !busy && <Text style={s.warn}>先に位置の解除とペアリング状態を確認してください。</Text>}
      <Button label="歩行連動を開始" primary press={confirm} disabled={locked || !origin || disabled}/>
    </>}
    <Text style={s.warn}>端末を縦向きで水平に持ち、上端を進行方向に向けてください。歩数計の更新には遅れがあり、向きや歩幅による誤差が積み重なります。</Text>
  </ScrollView>;
}

const s = StyleSheet.create({
  body: { padding: 14, gap: 10, maxWidth: 580, width: '100%', alignSelf: 'center' },
  card: { gap: 8, padding: 14, borderRadius: 16, backgroundColor: 'white' },
  row: { flexDirection: 'row', gap: 8 },
  text: { fontSize: 15, lineHeight: 22, color: '#283c54' },
  title: { fontWeight: '700', fontSize: 16, color: '#154778', fontVariant: ['tabular-nums'] },
  button: { flexGrow: 1, alignItems: 'center', justifyContent: 'center', borderRadius: 13, minHeight: 46, backgroundColor: '#deebfc' },
  blue: { backgroundColor: '#095dcc' },
  warn: { color: '#854600', lineHeight: 21 },
  map: { height: 245, overflow: 'hidden', borderRadius: 14 },
});
