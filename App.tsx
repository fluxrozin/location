import { requireOptionalNativeModule } from 'expo';
import { useCallback, useEffect, useState } from 'react';
import { Alert, AppState, Keyboard, Pressable, SafeAreaView, ScrollView, StatusBar, StyleSheet, Text, TextInput, View } from 'react-native';
import { Controller, Mock, parsePoint, stations, type Action, type Simulator, type Status } from './simulator';

const native = requireOptionalNativeModule<Simulator>('LocationSession');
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
  const disconnected = status.state === 'disconnected';
  const recovery = status.state === 'unknown';
  const routeBlocked = busy || (!disconnected && !recovery) || !!status.fingerprint;
  const unavailable = blocked || (!mock && (status.pairing !== 'stored' || !!status.fingerprint));
  const cannotSet = unavailable || (!mock && recovery);
  function move(point: typeof stations[keyof typeof stations]) {
    Keyboard.dismiss();
    setLat(String(point.latitude));
    setLon(String(point.longitude));
    void run(point);
  }
  function removePairing() {
    Alert.alert('ペアリング情報を削除しますか？', 'このアプリから削除します。PC側の記録とiPhone側の信頼設定は残ります。', [
      { text: 'キャンセル', style: 'cancel' },
      { text: '削除', style: 'destructive', onPress: () => run('removePairing') },
    ]);
  }
  function submit() {
    Keyboard.dismiss();
    const point = parsePoint(lat, lon);
    if (point) void run(point);
    else update({ ...status, message: '緯度は−90〜90、経度は−180〜180の半角数値で入力してください。' });
  }

  return <>
    <View style={s.row}>
      <Button title="実機" primary={!mock} disabled={busy} onPress={() => mock && switchMode()}/>
      <Button title="モック" primary={mock} disabled={busy || (!mock && (!!status.fingerprint || (!disconnected && status.state !== 'error')))} onPress={() => !mock && switchMode()}/>
    </View>
    <Text style={s.notice}>{mock ? 'モック・端末の現在地は変わりません' : '実機の位置を変更します。他のアプリにも影響するため、使用後は必ず解除してください。'}</Text>
    <View style={s.card}>
      <Text style={s.label}>{mock ? '接続状態' : '認証セッション'}　{busy ? '処理中…' : labels[status.state]}</Text>
      <Text style={s.result} accessibilityLiveRegion="polite">{busy && !mock ? '処理中… 完了までこの画面を開いてください。' : status.message}</Text>
      {!mock && <>
        <Text style={s.result}>設定中はWi-FiとVPNの状態を維持し、マップの現在地で反映と解除を確認してください。</Text>
        {status.state === 'active' || recovery ? null : status.state === 'ready'
          ? <Button title="切断" disabled={busy} onPress={() => run('disconnect')}/>
          : <Button title="認証してDVTに接続" primary disabled={busy || !disconnected || status.pairing !== 'stored'} onPress={() => run('connect')}/>}
        <Button title="Bonjour・TCP診断" disabled={busy || !native || !disconnected || !!status.fingerprint} onPress={() => run('diagnose')}/>
      </>}
      <View style={s.row}>
        <Button title={mock ? "再確認" : "状態を再表示"} disabled={busy || !controller} onPress={() => run('refresh')}/>
        {mock && <Button title="接続" disabled={busy || !controller} onPress={() => run('connect')}/>}
        {mock && <Button title="切断" disabled={blocked || status.state === 'disconnected'} onPress={() => run('disconnect')}/>}
      </View>
    </View>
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
    <View style={s.card}>
      <Text style={s.label}>駅をタップしてすぐに設定</Text>
      <View style={s.row}>
        <Button title="東京駅" disabled={cannotSet} onPress={() => move(stations.東京駅)}/>
        <Button title="大阪駅" disabled={cannotSet} onPress={() => move(stations.大阪駅)}/>
      </View>
      <Text style={s.label}>緯度　−90 〜 90</Text>
      <TextInput accessibilityLabel="緯度" style={s.input} keyboardType="numbers-and-punctuation"
        placeholder="35.681236" value={lat} onChangeText={setLat} editable={!busy}/>
      <Text style={s.label}>経度　−180 〜 180</Text>
      <TextInput accessibilityLabel="経度" style={s.input} keyboardType="numbers-and-punctuation"
        placeholder="139.767125" value={lon} onChangeText={setLon} editable={!busy}/>
      <View style={s.row}>
        <Button title="設定" primary disabled={cannotSet} onPress={submit}/>
        <Button title={recovery && !mock ? '再接続して解除' : '解除'} primary={!mock && (recovery || status.state === 'active')} disabled={unavailable} onPress={() => run('clear')}/>
      </View>
    </View>
    {!mock && <View style={s.card}>
      <Text style={s.label}>ペアリング　v0.4.0</Text>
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
  </>;
}

const s = StyleSheet.create({
  code: { fontSize: 22, fontWeight: '700', color: '#095dcc', letterSpacing: 2 },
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
