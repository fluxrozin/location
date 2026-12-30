import { useEffect, useRef, useState } from 'react';
import { Alert, Keyboard, Pressable, ScrollView, StyleSheet, Text, TextInput, View, type GestureResponderEvent } from 'react-native';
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

function Stick({ service, drag }: { service: Simulator; drag: (active: boolean) => void }) {
  const [knob, setKnob] = useState({ x: 0, y: 0 });
  const vector = useRef(knob);
  const active = useRef(false);
  useEffect(() => {
    let sending = false;
    const id = setInterval(async () => {
      if (!active.current || sending) return;
      sending = true;
      const { x, y } = vector.current;
      try { await service.steer?.(x, -y); } catch { /* Native input expires automatically. */ }
      finally { sending = false; }
    }, 150);
    return () => {
      clearInterval(id);
      drag(false);
      void service.steer?.(0, 0).catch(() => {});
    };
  }, [service, drag]);
  function point({ nativeEvent: e }: GestureResponderEvent) {
    const x = e.locationX - 75, y = e.locationY - 75;
    const scale = Math.max(53, Math.hypot(x, y));
    vector.current = { x: x / scale, y: y / scale };
    setKnob(vector.current);
  }
  function release() {
    active.current = false;
    drag(false);
    setKnob({ x: 0, y: 0 });
    void service.steer?.(0, 0).catch(() => {});
  }
  return <View style={s.stick} accessibilityLabel="上が北。倒す量で速度を調整"
    onStartShouldSetResponder={() => true} onResponderGrant={e => { drag(true); active.current = true; point(e); }}
    onResponderMove={point} onResponderRelease={release} onResponderTerminate={release}>
    <Text pointerEvents="none" style={s.north}>北</Text>
    <View pointerEvents="none" style={[s.knob, { left: 53 + knob.x * 53, top: 53 + knob.y * 53 }]}/>
  </View>;
}

type Props = {
  service: Simulator | null; status: Status; busy: boolean; disabled: boolean;
  points: Point[]; change: (points: Point[]) => void; selected: Place | null;
  speed: string; setSpeed: (value: string) => void;
  hold?: Hold; start: (plan: Plan) => void; toggle: () => void;
};

export function MovementPanel({ service, status, busy, disabled, points, change, selected,
  speed, setSpeed, hold, start, toggle }: Props) {
  const [dragging, drag] = useState(false);
  const [loading, load] = useState(false);
  const [focus, setFocus] = useState(true);
  const manual = status.manual === 'yes';
  const playing = status.movement === 'playing';
  const last = points[points.length - 1];
  const marker = status.movement ? { latitude: Number(status.moveLat), longitude: Number(status.moveLon) } : last;
  const kmh = /^\d+(?:\.\d*)?$/.test(speed) ? Number(speed) : NaN;
  const route = { points, manual: false, speed: kmh };
  const stick = { points: last ? [last] : [], manual: true, speed: kmh };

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
      const replace = () => { setFocus(next.length === 1); change(next); };
      if (!points.length) replace();
      else Alert.alert('今の経路を置き換えますか？', 'GPXから' + next.length + '点を読み込みました。', [
        { text: 'キャンセル', style: 'cancel' }, { text: '置き換える', onPress: replace },
      ]);
    } catch {
      Alert.alert('読み込めません', 'UTF-8の.gpxファイル、5 MB・5,000点以内で確認してください。');
    } finally { load(false); }
  }

  return <ScrollView scrollEnabled={!dragging} automaticallyAdjustKeyboardInsets
    keyboardShouldPersistTaps="handled" contentContainerStyle={s.body}>
    <Text style={s.bold}>{status.movement
      ? (playing ? '移動中' : '一時停止中') + '　' + status.meters + ' m　' +
        (manual ? '手動' : status.waypoint + ' / ' + points.length + ' 点通過')
      : '経由地点　' + points.length + ' / 5,000'}</Text>
    {MapView && <MapView style={s.map} pathPoints={points}
      target={marker ? { latitude: marker.latitude, longitude: marker.longitude,
        focus: status.movement ? (manual ? 2 : 0) : Number(focus && points.length === 1) } : {}}
      onPick={event => add(event.nativeEvent)}/>}
    {status.movement ? <>
      {manual && playing && service && <Stick service={service} drag={drag}/>}
      <Button primary label={playing ? '一時停止' : '再開'} disabled={busy} press={toggle}/>
      <Text style={s.note}>{manual ? '上が北。指を離すと停止します。' : '終点では最後の位置を保持します。'}
        一時停止中も維持時間は進みます。終了は画面上部の「停止・解除」。</Text>
    </> : <>
      <Text style={s.note}>長押しで地点を追加。青い線は追加順です。道路には沿いません。</Text>
      {selected && <Button label={'地図の選択地点を追加　' + selected.name} disabled={busy || loading}
        press={() => add(selected, true)}/>}
      <View style={s.row}>
        <Button label="GPX読込" disabled={busy || loading || !service?.pickGPX} press={pick}/>
        <Button label="1点戻す" disabled={!last || busy || loading} press={() => change(points.slice(0, -1))}/>
        <Button label="全消去" disabled={!last || busy || loading} press={() => Alert.alert('経路を消去しますか？', undefined,
          [{ text: '戻る' }, { text: '消去', style: 'destructive', onPress: () => change([]) }])}/>
      </View>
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
      <Text style={s.note}>{!service ? '移動は実機専用です。' : disabled ? '接続状態と位置維持・診断の終了を確認してください。'
        : hold ? '開始から' + hold.minutes + '分維持・' + (hold.autoClear ? '時間終了時に自動解除' : '手動解除')
        : '前面のみ。背景でルートを再生するには「接続」で位置維持の同時開始をオンにしてください。'}</Text>
      <Button label="ルート再生・先頭から" primary disabled={!service || disabled || loading || !validPlan(route)}
        press={() => { Keyboard.dismiss(); start(route); }}/>
      <Button label="ジョイスティック・最終点から" disabled={!service || disabled || loading || !validPlan(stick)}
        press={() => { Keyboard.dismiss(); start(stick); }}/>
      <Text style={s.note}>再生には異なる2点、手動には1点必要です。他のアプリにも影響します。終点到達後も解除してください。</Text>
    </>}
  </ScrollView>;
}

const s = StyleSheet.create({
  body: { gap: 10, padding: 16, paddingBottom: 44 },
  row: { flexDirection: 'row', alignItems: 'center', gap: 8 },
  bold: { fontWeight: '700', fontSize: 15, color: '#104b90' },
  note: { fontSize: 14, lineHeight: 21, color: '#384961' },
  button: { minHeight: 46, flexGrow: 1, alignItems: 'center', justifyContent: 'center', borderRadius: 13, backgroundColor: '#deebfc' },
  primary: { backgroundColor: '#095fc5' },
  input: { flex: 1, borderRadius: 12, backgroundColor: 'white', padding: 12, fontSize: 17 },
  map: { height: 235, borderRadius: 16, overflow: 'hidden' },
  stick: { width: 150, height: 150, borderRadius: 75, alignSelf: 'center', backgroundColor: '#d3e5fa' },
  knob: { position: 'absolute', width: 44, height: 44, borderRadius: 22, backgroundColor: '#095fc5' },
  north: { alignSelf: 'center', marginTop: 5, color: '#104b90' },
});
