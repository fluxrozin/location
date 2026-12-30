import { useEffect, useRef, useState } from 'react';
import { Alert, Pressable, ScrollView, StyleSheet, Text, View } from 'react-native';
import { stations, type Point, type Status } from './simulator';

type Report = Record<string, string>;
export interface MotionService {
  startMotionTest(): Promise<Report>;
  readMotionTest(): Promise<Report>;
  stopMotionTest(discard: boolean): Promise<Report>;
}

function value(raw: string | undefined, unit: string, precision = 0) {
  return raw == null ? '—' : Number(raw).toFixed(precision) + unit;
}

function Counts({ data, sensor }: { data: Report; sensor: string }) {
  const last = data[sensor + 'At'], bg = data[sensor + 'BGAt'];
  return <>
    <Text style={s.text}>受信 {data[sensor]} 回　うち背景 {data[sensor + 'BG']} 回</Text>
    {last != null && <Text style={s.text}>最終受信　開始から {last} 秒{bg != null && '（背景 ' + bg + ' 秒）'}</Text>}
    {!!data[sensor + 'Note'] && <Text style={s.warn}>{data[sensor + 'Note']}</Text>}
  </>;
}

type Props = {
  service: MotionService; status: Status; busy: boolean; disabled: boolean; foreground: boolean;
  setStation: (point: Point) => void;
};

export function MotionPanel({ service, status, busy, disabled, foreground, setStation }: Props) {
  const [report, update] = useState<Report>({});
  const [waiting, wait] = useState(false);
  const [error, fail] = useState(false);
  const request = useRef(0);
  const running = report.state === '測定中';
  const active = status.state === 'active';
  const hold = status.trialMode === 'hold' && status.trialState === 'running';
  const locked = waiting || busy;
  useEffect(() => () => {
    request.current++;
    void service.stopMotionTest(true).catch(() => {});
  }, [service]);

  useEffect(() => {
    if (!foreground || !running || waiting) return;
    const id = request.current;
    let mounted = true;
    let timer: ReturnType<typeof setTimeout>;
    async function poll() {
      try {
        const data = await service.readMotionTest();
        if (!mounted || request.current !== id) return;
        update(data);
        fail(!data.state);
      } catch {
        if (mounted && request.current === id) fail(true);
      }
      if (mounted && request.current === id) timer = setTimeout(poll, 1000);
    }
    void poll();
    return () => { mounted = false; clearTimeout(timer); };
  }, [foreground, running, waiting, service]);

  async function perform(action: 'start' | 'stop' | 'clear') {
    const id = ++request.current;
    wait(true);
    try {
      const data = action === 'start' ? await service.startMotionTest() : await service.stopMotionTest(action === 'clear');
      if (request.current === id) {
        update(data);
        fail(action !== 'clear' && !data.state);
      }
    } catch {
      if (request.current === id) fail(true);
    } finally {
      if (request.current === id) wait(false);
    }
  }

  return <ScrollView contentContainerStyle={s.body}>
    <View style={s.card}>
      <Text style={s.title}>モーションセンサー　{report.state ?? '未測定'}</Text>
      <Text style={s.text}>最大5分間。実際の歩行と端末の向きを測ります。センサー値で位置は変えません。</Text>
      {!active && !running && !report.state && <>
        <Text style={s.text}>位置を変えずに測定できます。模擬位置でロック試験をする場合は先に駅を選んでください。</Text>
        <View style={s.row}>
          {(Object.keys(stations) as (keyof typeof stations)[]).map(name =>
            <Pressable key={name} accessibilityRole="button" disabled={disabled || waiting}
              style={[s.button, (disabled || waiting) && s.dim]}
              onPress={() => Alert.alert(name + 'に設定しますか？', '他のアプリにも影響します。5分維持・終了時の自動解除を要求します。開始できない場合は上部で解除してください。', [
                { text: '戻る', style: 'cancel' }, { text: '設定', onPress: () => setStation(stations[name]) },
              ])}><Text style={s.title}>{name}・5分</Text></Pressable>)}
        </View>
      </>}
      {active && <Text style={s.warn}>{hold ? '位置維持中・' + status.trialEnding :
        status.trialState === 'waiting' ? '位置維持の開始待ちです。' : '位置維持は動作していません。前面で測定し、最後に位置を解除してください。'}</Text>}
      {status.movement && <Text style={s.warn}>ルート再生を停止・解除してから測定してください。</Text>}
      <View style={s.row}>
        <Pressable accessibilityRole="button" disabled={locked || (!running && !!status.movement)}
          style={[s.button, s.blue, (locked || (!running && !!status.movement)) && s.dim]}
          onPress={() => void perform(running ? 'stop' : 'start')}>
          <Text style={s.white}>{running ? '測定を停止' : report.state ? '再測定' : '測定を開始'}</Text>
        </Pressable>
        {!!report.state && !running && <Pressable accessibilityRole="button" disabled={locked}
          style={s.button} onPress={() => void perform('clear')}><Text style={s.title}>結果を消去</Text></Pressable>}
      </View>
      {error && <Text style={s.warn}>センサー診断に失敗しました。診断を開き直してください。</Text>}
      <Text style={s.warn}>タブ・診断の切り替えで測定と結果を破棄します。測定停止だけでは位置は解除されません。</Text>
    </View>
    {!!report.state && <>
      <Text style={s.title}>開始から {report.seconds} 秒　{running ? '測定中' : '結果'}</Text>
      <View style={s.card}>
        <Text style={s.title}>歩数　{value(report.steps, ' 歩')}　推定距離　{value(report.meters, ' m', 1)}</Text>
        <Counts data={report} sensor="walk"/>
        <Text style={s.text}>歩数は開始からの累計です。歩き始めてから反映まで時間がかかることがあります。</Text>
      </View>
      <View style={s.card}>
        <Text style={s.title}>磁北からの方位　{value(report.heading, '°', 1)}</Text>
        <Text style={s.text}>精度　{value(report.accuracy, '°', 1)}　縦持ちで端末の上端が向く方向</Text>
        <Counts data={report} sensor="compass"/>
      </View>
      <View style={s.card}>
        <Text style={s.title}>端末の回転　{value(report.rotation, '°')}（右が正）</Text>
        <Text style={s.text}>方向転換の目安　{value(report.turns, ' 回')}　最大加速度　{value(report.peak, ' G', 2)}</Text>
        <Text style={s.text}>60°ごとに検出。1秒を超える姿勢データの空白　{value(report.gaps, ' 回')}</Text>
        <Counts data={report} sensor="motion"/>
      </View>
      <Text style={s.text}>背景回数はアプリが背景にいる間の受信です。復帰後にまとめて届く歩数だけでは、ロック中の更新は確認できません。— は未取得です。</Text>
    </>}
  </ScrollView>;
}

const s = StyleSheet.create({
  body: { padding: 14, gap: 12, maxWidth: 580, width: '100%', alignSelf: 'center' },
  card: { gap: 9, padding: 16, borderRadius: 18, backgroundColor: 'white' },
  row: { flexDirection: 'row', gap: 10 },
  text: { color: '#273b55', lineHeight: 21, fontSize: 15, fontVariant: ['tabular-nums'] },
  title: { color: '#17487c', fontSize: 16, fontWeight: '700' },
  white: { color: 'white', fontSize: 16, fontWeight: '700' },
  button: { flex: 1, backgroundColor: '#e1edff', minHeight: 46, alignItems: 'center', justifyContent: 'center', borderRadius: 12 },
  blue: { backgroundColor: '#095dcc' },
  dim: { opacity: 0.45 },
  warn: { color: '#854600', lineHeight: 21 },
});
