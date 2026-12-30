import { estimate, formatDistance, maxRoutes, modes, routeLength, validSpeed, type Playback, type SavedRoute } from './routes';
import type { useRoutes } from './useRoutes';
import { useMemo, useState } from 'react';
import { Alert, Keyboard, Pressable, ScrollView, StyleSheet, Text, TextInput, View } from 'react-native';
import { MapView } from './PlacePicker';
import { validPoint, type Place } from './places';
import { validPlan, type Hold, type Plan, type Point, type Simulator, type Status } from './simulator';

function Button({ label, press, disabled, primary }: {
  label: string; press: () => void; disabled?: boolean; primary?: boolean;
}) {
  return <Pressable accessibilityRole="button" disabled={disabled} onPress={press}
    style={[s.button, primary && s.primary, disabled && { opacity: 0.4 }]}>
    <Text style={[s.bold, primary && { color: 'white' }]}>{label}</Text>
  </Pressable>;
}

type Props = {
  service: Simulator | null; status: Status; busy: boolean; disabled: boolean;
  points: Point[]; change: (points: Point[]) => void; selected: Place | null;
  mode: Playback; setMode: (mode: Playback) => void; apply: (plan: Plan) => void;
  saved: ReturnType<typeof useRoutes>;
  speed: string; setSpeed: (value: string) => void;
  hold?: Hold; start: (plan: Plan) => void; toggle: () => void;
};

export function MovementPanel({ service, status, busy, disabled, points, change, selected,
  speed, setSpeed, hold, start, toggle, mode, setMode, saved, apply }: Props) {
  const [name, setName] = useState('');
  const [loading, load] = useState(false);
  const [focus, setFocus] = useState(true);
  const playing = status.movement === 'playing';
  const last = points[points.length - 1];
  const marker = status.movement ? { latitude: Number(status.moveLat), longitude: Number(status.moveLon) } : last;
  const kmh = /^\d+(?:\.\d*)?$/.test(speed) ? Number(speed) : NaN;
  const route = { points, speed: kmh, mode };
  const active = !!status.movement;
  const currentMode = status.mode ?? mode;
  const loop = currentMode === 'loop';
  const path = useMemo(() => loop && points.length > 1 ? [...points, points[0]] : points, [loop, points]);
  const length = useMemo(() => routeLength(points, mode), [points, mode]);
  const total = Number(status.totalMeters ?? length);
  const remaining = Number(status.remainingMeters ?? total);
  const actual = Number(status.kmh ?? kmh);
  const eta = estimate(remaining, actual, Date.now());
  const locked = busy || loading;
  const canEdit = !locked && saved.state === 'ready';

  function save() {
    const title = name.trim();
    if (!title || !validPlan(route)) return;
    const existing = saved.routes.some(r => r.name === title);
    if (!existing && saved.routes.length >= maxRoutes) return Alert.alert('保存は20件までです');
    const write = () => void saved.write([{ ...route, name: title }, ...saved.routes.filter(r => r.name !== title)]);
    if (existing) Alert.alert('同名のルートを上書きしますか？', title,
      [{ text: '戻る' }, { text: '上書き', onPress: write }]);
    else write();
  }
  function restore(item: SavedRoute) {
    const replace = () => {
      change(item.points);
      setMode(item.mode);
      setSpeed(String(item.speed));
      setName(item.name);
      setFocus(false);
    };
    if (!points.length) replace();
    else Alert.alert('編集中の経路を置き換えますか？', item.name,
      [{ text: '戻る' }, { text: '読み込む', onPress: replace }]);
  }

  function add({ latitude, longitude }: Point, center = false) {
    if (status.movement || busy || loading || !validPoint({ latitude, longitude })) return;
    if (points.length >= 5000) return Alert.alert('最大5,000点です');
    setFocus(center);
    change([...points, { latitude, longitude }]);
  }
  async function pick() {
    load(true);
    try {
      const next = await service?.pickGPX?.();
      if (!next?.length) return;
      const replace = () => { setName(''); setFocus(next.length === 1); change(next); };
      if (!points.length) replace();
      else Alert.alert('今の経路を置き換えますか？', 'GPXから' + next.length + '点を読み込みました。', [
        { text: 'キャンセル', style: 'cancel' }, { text: '置き換える', onPress: replace },
      ]);
    } catch {
      Alert.alert('読み込めません', 'UTF-8の.gpxファイル、5 MB・5,000点以内で確認してください。');
    } finally { load(false); }
  }

  return <ScrollView automaticallyAdjustKeyboardInsets
    keyboardShouldPersistTaps="handled" contentContainerStyle={s.body}>
    <Text style={s.bold}>{status.movement
      ? (playing ? '移動中' : '一時停止中') + '　' + status.meters + ' m　' +
        status.waypoint + ' / ' + status.pointCount + ' 点通過'
      : '経由地点　' + points.length + ' / 5,000'}</Text>
    {total > 0 && <View style={s.summary}>
      <Text style={s.bold}>{modes[currentMode]}　{loop ? (status.lap ?? '1') + '周目・1周' : '全長'} {formatDistance(total)}
        {active && '　' + Number(actual.toFixed(3)) + ' km/h'}</Text>
      {eta && <Text style={s.note}>{active ? '残り ' + formatDistance(remaining) + '・' : '所要 '}
        {eta.duration}{playing && (loop ? '　次の通過 ' : '　到着予定 ') + eta.arrival}</Text>}
      {playing && eta && status.trialEnding === '終了時に解除' && eta.seconds > Number(status.remainingSeconds) &&
        <Text style={s.warn}>到着前に自動解除の予定です。</Text>}
    </View>}
    {MapView && <MapView style={s.map} pathPoints={path}
      target={marker ? { latitude: marker.latitude, longitude: marker.longitude,
        focus: Number(!status.movement && focus && points.length === 1) } : {}}
      onPick={event => add(event.nativeEvent)}/>}
    {status.movement ? <>
      <Button primary label={playing ? '一時停止' : '再開'} disabled={busy} press={toggle}/>
      <Text style={s.note}>{loop ? '出発点に戻るたびに次の周を開始します。' : '終点では最後の位置を保持します。'}
        一時停止中も維持時間は進みます。終了は画面上部の「停止・解除」。</Text>
    </> : <>
      <Text style={s.note}>長押しで地点を追加。青い線は追加順です。道路には沿いません。</Text>
      {selected && <Button label={'地図の選択地点を追加　' + selected.name} disabled={busy || loading}
        press={() => add(selected, true)}/>}
      <View style={s.row}>
        <Button label="GPX読込" disabled={busy || loading || !service?.pickGPX} press={pick}/>
        <Button label="1点戻す" disabled={!last || busy || loading} press={() => change(points.slice(0, -1))}/>
        <Button label="全消去" disabled={!last || busy || loading} press={() => Alert.alert('経路を消去しますか？', undefined,
          [{ text: '戻る' }, { text: '消去', style: 'destructive', onPress: () => { change([]); setName(''); } }])}/>
      </View>
      <View style={s.row}>
        {(Object.keys(modes) as Playback[]).map(key =>
          <Button key={key} label={modes[key]} primary={mode === key} disabled={locked} press={() => setMode(key)}/>)}
      </View>
      <Text style={s.note}>{loop ? '終点から出発点まで直線で戻り、解除まで繰り返します。'
        : mode === 'roundTrip' ? '終点で折り返し、同じ道を戻って終了します。' : '最後の地点で再生を終了します。'}</Text>
      <Button label="出発点と終点を入れ替える" disabled={locked || points.length < 2}
        press={() => change([...points].reverse())}/>
      {points.length > 1 && <Text style={s.note}>出発　{points[0].latitude.toFixed(5)}, {points[0].longitude.toFixed(5)}</Text>}
    </>}
      <View style={s.row}>
        {([['徒歩', '4.8'], ['自転車', '15'], ['自動車', '40']] as const).map(([label, value]) =>
          <Button key={label} label={label} primary={speed === value} press={() => setSpeed(value)}/>)}
      </View>
      <View style={s.row}>
        <Text style={s.bold}>速度</Text>
        <TextInput accessibilityLabel="速度" style={s.input} keyboardType="decimal-pad" value={speed}
          onChangeText={value => setSpeed(value.replace(',', '.'))}/>
        <Text style={s.note}>km/h（0.1〜300）</Text>
      </View>
    {active ? <Button primary label="速度を適用" disabled={busy || !validSpeed(kmh) || Math.abs(actual - kmh) < 1e-9}
        press={() => { Keyboard.dismiss(); apply(route); }}/> : <>
      <Text style={s.note}>{!service ? '移動は実機専用です。' : disabled ? '接続状態と位置維持・診断の終了を確認してください。'
        : hold ? '開始から' + hold.minutes + '分維持・' + (hold.autoClear ? '時間終了時に自動解除' : '手動解除')
        : '前面のみ。背景でルートを再生するには「接続」で位置維持の同時開始をオンにしてください。'}</Text>
      <Button label="ルート再生・先頭から" primary disabled={!service || disabled || loading || !validPlan(route)}
        press={() => { Keyboard.dismiss(); start(route); }}/>
      <Text style={s.note}>再生には異なる地点が2点以上必要です。他のアプリにも影響します。終点到達後も解除してください。</Text>
      {service && <View style={s.summary}>
        <Text style={s.bold}>端末に保存したルート　{saved.routes.length} / {maxRoutes}</Text>
        <View style={s.row}>
          <TextInput style={s.input} accessibilityLabel="ルート名" placeholder="ルート名" value={name}
            maxLength={40} onChangeText={setName}/>
          <Button label="保存" disabled={!canEdit || !name.trim() || !validPlan(route)} press={save}/>
        </View>
        {saved.state === 'error' && <Text style={s.warn}>保存データを読み込めません。ロック解除後に開き直してください。</Text>}
        {saved.routes.map(item => <View key={item.name} style={s.row}>
          <Pressable accessibilityRole="button" disabled={!canEdit} style={{ flex: 1 }} onPress={() => restore(item)}>
            <Text numberOfLines={1} style={s.bold}>{item.name}　›</Text>
            <Text style={s.note}>{modes[item.mode]}・{item.points.length}点・{item.speed} km/h</Text>
          </Pressable>
          <Pressable accessibilityRole="button" disabled={!canEdit} style={{ padding: 12 }}
            onPress={() => Alert.alert('保存ルートを削除しますか？', item.name, [
              { text: '戻る' }, { text: '削除', style: 'destructive',
                onPress: () => void saved.write(saved.routes.filter(r => r.name !== item.name)) },
            ])}><Text style={s.warn}>削除</Text></Pressable>
        </View>)}
      </View>}
    </>}
  </ScrollView>;
}

const s = StyleSheet.create({
  summary: { padding: 12, borderRadius: 14, gap: 8, backgroundColor: '#e9f1fc' },
  warn: { color: '#983e15', fontWeight: '600' },
  body: { gap: 10, padding: 16, paddingBottom: 44 },
  row: { flexDirection: 'row', alignItems: 'center', gap: 8 },
  bold: { fontWeight: '700', fontSize: 15, color: '#104b90' },
  note: { fontSize: 14, lineHeight: 21, color: '#384961' },
  button: { minHeight: 46, flexGrow: 1, alignItems: 'center', justifyContent: 'center', borderRadius: 13, backgroundColor: '#deebfc' },
  primary: { backgroundColor: '#095fc5' },
  input: { flex: 1, borderRadius: 12, backgroundColor: 'white', padding: 12, fontSize: 17 },
  map: { height: 235, borderRadius: 16, overflow: 'hidden' },
});
