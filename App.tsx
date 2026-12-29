import { requireOptionalNativeModule } from 'expo';
import { useCallback, useEffect, useState } from 'react';
import { AppState, Keyboard, Pressable, SafeAreaView, ScrollView, StatusBar, StyleSheet, Text, TextInput, View } from 'react-native';
import { Controller, Mock, parsePoint, type Action, type Simulator, type Status } from './simulator';

const native = requireOptionalNativeModule<Simulator>('LocationSession');
const labels = { disconnected: '未接続', ready: '接続済み', active: '設定済み', unknown: '状態不明', error: '利用不可' };
const missing: Status = { state: 'error', message: 'Swiftモジュールがありません。実機用ビルドで確認してください。' };

function Button({ title, onPress, disabled, primary = false }: {
  title: string; onPress: () => void; disabled: boolean; primary?: boolean;
}) {
  return <Pressable accessibilityRole="button" disabled={disabled} onPress={onPress}
    style={({ pressed }) => [s.button, primary && s.primary, (disabled || pressed) && { opacity: 0.5 }]}>
    <Text style={[s.action, primary && { color: 'white' }]}>{title}</Text>
  </Pressable>;
}

export default function App() {
  const [mock, setMock] = useState(false);
  const [lat, setLat] = useState('');
  const [lon, setLon] = useState('');
  return <SafeAreaView style={s.page}>
    <StatusBar barStyle="dark-content"/>
    <ScrollView contentContainerStyle={s.body} keyboardShouldPersistTaps="handled" automaticallyAdjustKeyboardInsets>
      <Text style={s.title}>Location</Text>
      <Panel key={String(mock)} mock={mock} switchMode={() => setMock(!mock)}
        lat={lat} lon={lon} setLat={setLat} setLon={setLon}/>
    </ScrollView>
  </SafeAreaView>;
}

function Panel({ mock, switchMode, lat, lon, setLat, setLon }: {
  mock: boolean; switchMode: () => void; lat: string; lon: string;
  setLat: (s: string) => void; setLon: (s: string) => void;
}) {
  const [controller] = useState(() => mock ? new Controller(new Mock()) : native && new Controller(native));
  const [status, update] = useState<Status>(controller ? { state: 'disconnected', message: '確認中' } : missing);
  const [busy, setBusy] = useState(false);
  const run = useCallback(async (action: Action) => {
    if (!controller || controller.busy) return;
    setBusy(true);
    const result = await controller.run(action);
    if (result) update(result);
    setBusy(false);
  }, [controller]);

  useEffect(() => {
    void run('refresh');
    const sub = AppState.addEventListener('change', state => {
      if (state === 'active') void run('refresh');
    });
    return () => sub.remove();
  }, [run]);

  const blocked = busy || !controller || status.state === 'error';
  const locked = !mock && ['active', 'unknown'].includes(status.state);
  function submit() {
    Keyboard.dismiss();
    const point = parsePoint(lat, lon);
    if (point) void run(point);
    else update({ ...status, message: '緯度は−90〜90、経度は−180〜180の半角数値で入力してください。' });
  }

  return <>
    <View style={s.row}>
      <Button title="実機" primary={!mock} disabled={busy} onPress={() => mock && switchMode()}/>
      <Button title="モック" primary={mock} disabled={busy || locked} onPress={() => !mock && switchMode()}/>
    </View>
    <Text style={s.notice}>{mock ? 'モック・端末の現在地は変わりません' : '実機での位置変更は他のアプリにも影響する可能性があります。反映はアプリによって異なります。'}</Text>
    <View style={s.card}>
      <Text style={s.label}>緯度　−90 〜 90</Text>
      <TextInput accessibilityLabel="緯度" style={s.input} keyboardType="numbers-and-punctuation"
        placeholder="35.681236" value={lat} onChangeText={setLat} editable={!busy}/>
      <Text style={s.label}>経度　−180 〜 180</Text>
      <TextInput accessibilityLabel="経度" style={s.input} keyboardType="numbers-and-punctuation"
        placeholder="139.767125" value={lon} onChangeText={setLon} editable={!busy}/>
      <View style={s.row}>
        <Button title="設定" primary disabled={blocked} onPress={submit}/>
        <Button title="解除" disabled={blocked} onPress={() => run('clear')}/>
      </View>
    </View>
    <View style={s.card}>
      <Text style={s.label}>接続状態　{busy ? '処理中…' : labels[status.state]}</Text>
      <Text style={s.result} accessibilityLiveRegion="polite">直近の結果　{status.message}</Text>
      <View style={s.row}>
        <Button title="再確認" disabled={busy || !controller} onPress={() => run('refresh')}/>
        <Button title="接続" disabled={busy || !controller} onPress={() => run('connect')}/>
        <Button title="切断" disabled={blocked || status.state === 'disconnected'} onPress={() => run('disconnect')}/>
      </View>
    </View>
  </>;
}

const s = StyleSheet.create({
  page: { flex: 1, backgroundColor: '#f2f4f8' },
  body: { padding: 20, gap: 14, maxWidth: 580, width: '100%', alignSelf: 'center' },
  title: { fontWeight: '800', fontSize: 35, color: '#122338' },
  card: { backgroundColor: 'white', padding: 18, borderRadius: 20, gap: 12 },
  row: { flexDirection: 'row', gap: 8 },
  label: { color: '#344963', fontWeight: '600', fontSize: 15 },
  input: { padding: 12, backgroundColor: '#f3f6fa', fontSize: 21, borderRadius: 10, color: '#122338', fontVariant: ['tabular-nums'] },
  notice: { color: '#854600', lineHeight: 21 },
  result: { color: '#253950', lineHeight: 23, fontSize: 16 },
  button: { flex: 1, backgroundColor: '#e1edff', minHeight: 46, justifyContent: 'center', alignItems: 'center', borderRadius: 12 },
  primary: { backgroundColor: '#095dcc' },
  action: { fontWeight: '600', color: '#064ba6', fontSize: 16 },
});
