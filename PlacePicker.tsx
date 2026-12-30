import { requireNativeView, requireOptionalNativeModule } from 'expo';
import { useRef, useState } from 'react';
import { Alert, Keyboard, Pressable, ScrollView, StyleSheet, Switch, Text, TextInput, View, type ViewProps } from 'react-native';
import { addPlace, key, place, validPoint, type Match, type Place } from './places';
import { parsePoint, stations, type Point } from './simulator';
import type { usePlaces } from './usePlaces';

const service = requireOptionalNativeModule<{ searchPlaces(query: string): Promise<Match[]> }>('LocationSession');
export const MapView = service && requireNativeView<ViewProps & {
  pathPoints?: Point[];
  target: Record<string, number>;
  onPick: (event: { nativeEvent: Point }) => void;
}>('LocationSession');

export type Places = ReturnType<typeof usePlaces>;
export type Tab = '診断' | '移動' | '地図' | '地点' | '接続';

function Search({ choose }: { choose: (item: Place) => void }) {
  const [query, setQuery] = useState('');
  const [results, setResults] = useState<Match[]>([]);
  const [message, setMessage] = useState('');
  const sequence = useRef(0);
  function reset(text = '') {
    sequence.current++;
    setQuery(text);
    setResults([]);
    setMessage('');
  }
  async function search() {
    const term = query.trim();
    if (!term || !service) return;
    Keyboard.dismiss();
    const id = ++sequence.current;
    setMessage('検索中…');
    setResults([]);
    try {
      const found = (await service.searchPlaces(term)).filter(validPoint);
      if (id !== sequence.current) return;
      setResults(found);
      setMessage(found.length ? '' : '候補がありません。地名を加えて検索してください。');
    } catch {
      if (id === sequence.current) setMessage('検索できませんでした。通信環境を確認してください。');
    }
  }
  return <>
    <View style={s.row}>
      <TextInput style={s.input} placeholder="住所・施設名を検索" accessibilityLabel="住所・施設名"
        value={query} onChangeText={reset} returnKeyType="search" onSubmitEditing={search}
        maxLength={120} clearButtonMode="while-editing" autoCorrect={false}/>
      <Pressable onPress={search} disabled={!query.trim()} style={s.chip}><Text style={s.link}>検索</Text></Pressable>
    </View>
    {!!message && <Text style={s.hint}>{message}</Text>}
    {results.length > 0 && <View>
      {results.map((item, index) => <Pressable key={index} style={s.line} onPress={() => {
        reset(); choose(place(item, item.name));
      }}>
        <Text style={s.title}>{item.name}</Text>
        <Text numberOfLines={1} style={s.hint}>{item.address}</Text>
      </Pressable>)}
      <Pressable style={s.chip} onPress={() => reset()}><Text style={s.link}>候補を閉じる</Text></Pressable>
    </View>}
  </>;
}

export function PlacePicker({ selected, choose, places, move, disabled, busy }: {
  selected: Place | null; choose: (item: Place) => void; places: Places;
  move: (item: Place) => void; disabled: boolean; busy: boolean;
}) {
  const [lat, setLat] = useState(selected ? String(selected.latitude) : '');
  const [lon, setLon] = useState(selected ? String(selected.longitude) : '');
  const [focus, setFocus] = useState(true);
  const [revision, setRevision] = useState(0);
  const [expanded, expand] = useState(!MapView);
  const [editing, setEditing] = useState(false);
  const { library, loaded, change } = places;
  const saved = selected && library.favorites.find(p => key(p) === key(selected));
  function show(item: Place, center = true) {
    Keyboard.dismiss();
    setFocus(center);
    setRevision(n => n + 1);
    setEditing(false);
    setLat(String(item.latitude));
    setLon(String(item.longitude));
    choose(item);
  }
  function favorite() {
    if (!selected) return;
    if (!saved && library.favorites.length >= 100) {
      Alert.alert('お気に入りは100件までです'); return;
    }
    Alert.prompt('お気に入りの名前', key(selected), [
      { text: 'キャンセル', style: 'cancel' },
      { text: '保存', onPress: (name?: string) => change(old => ({ ...old,
        favorites: addPlace(old.favorites, place(selected, name || selected.name), 100) })) },
    ], 'plain-text', saved?.name ?? selected.name);
  }
  const point = parsePoint(lat, lon);
  return <>
    {MapView && <>
      <Search choose={item => show(item)}/>
      <MapView style={s.map} target={selected ? { latitude: selected.latitude, longitude: selected.longitude,
        focus: focus ? 1 : 0, revision } : {}}
        onPick={({ nativeEvent }) => { if (validPoint(nativeEvent)) show(place(nativeEvent, '地図上の地点'), false); }}/>
    </>}
    <View style={s.row}>
      <View style={s.grow}>
        <Text style={s.title} numberOfLines={1}>{saved?.name ?? selected?.name ?? (MapView ? '地図を長押しして地点を選択' : '座標を入力して選択')}</Text>
        <Text style={s.hint}>{selected ? key(selected) : 'ピンは送信候補です'}</Text>
      </View>
      <Pressable disabled={!selected || !loaded} style={s.chip} onPress={favorite}>
        <Text style={s.link}>{saved ? '★ 編集' : '☆ 保存'}</Text>
      </Pressable>
    </View>
    {MapView && <Pressable accessibilityRole="button" accessibilityState={{ expanded }}
      style={s.toggle} onPress={() => {
        Keyboard.dismiss();
        if (expanded && editing) {
          setLat(selected ? String(selected.latitude) : '');
          setLon(selected ? String(selected.longitude) : '');
          setEditing(false);
        }
        expand(!expanded);
      }}>
      <Text style={s.link}>{expanded ? (editing ? '入力を取り消して閉じる' : '座標入力を閉じる') : '緯度・経度を入力'}</Text>
    </Pressable>}
    {expanded && <>
    <Text style={s.hint}>座標入力　緯度 / 経度</Text>
    <View style={s.row}>
      <TextInput style={s.input} accessibilityLabel="緯度" placeholder="緯度" value={lat}
        keyboardType="numbers-and-punctuation" onChangeText={v => { setEditing(true); setLat(v); }}/>
      <TextInput style={s.input} accessibilityLabel="経度" placeholder="経度" value={lon}
        keyboardType="numbers-and-punctuation" onChangeText={v => { setEditing(true); setLon(v); }}/>
      <Pressable disabled={!point} style={s.chip} onPress={() => point && show(place(point, '入力座標'))}>
        <Text style={s.link}>表示</Text>
      </Pressable>
    </View>
    {editing && !point && <Text style={s.hint}>緯度は−90〜90、経度は−180〜180で入力してください。</Text>}
    </>}
    <Pressable accessibilityRole="button" disabled={disabled || !point} style={[s.send, (disabled || !point) && s.dim]}
      onPress={() => {
        if (!point || busy) return;
        const item = !editing && selected ? selected : place(point, '入力座標');
        if (editing) show(item);
        move(item);
      }}>
      <Text style={s.white}>{editing ? '入力した座標を設定' : '選択地点を設定'}</Text>
    </Pressable>
    <Text style={s.hint}>ワンタップで設定</Text>
    <View style={s.row}>
      {Object.entries(stations).map(([name, p]) => <Pressable key={name} accessibilityRole="button" accessibilityLabel={name + "にすぐ設定"} disabled={disabled}
        style={[s.chip, s.grow, disabled && s.dim]} onPress={() => {
          const item = place(p, name);
          show(item);
          move(item);
        }}><Text style={s.link}>{name}</Text></Pressable>)}
    </View>
    {MapView && <Text style={s.hint}>検索語はAppleの地図検索に送信されます。地図のピンは選択地点です。実際の反映はマップの現在地で確認してください。</Text>}
  </>;
}

export function PlaceList({ places, history, choose }: {
  places: Places; history: boolean; choose: (item: Place) => void;
}) {
  const { library, loaded, change } = places;
  const field = history ? 'history' : 'favorites';
  const items = library[field];
  return <ScrollView contentContainerStyle={s.list}>
    {history && <View style={s.row}>
      <Text style={[s.title, s.grow]}>実機への送信履歴を残す</Text>
      <Switch disabled={!loaded} value={library.recording} onValueChange={recording => change(old => ({ ...old, recording }))}/>
    </View>}
    <Text style={s.hint}>{history ? '最近送信した30地点を端末内に保存します。' : '地図で選んだ地点を最大100件保存できます。'}タップすると地図に表示します。</Text>
    {items.length === 0 && <Text style={s.title}>{history ? '送信履歴はありません' : 'お気に入りはありません'}</Text>}
    {items.map(item => <View style={[s.row, s.line]} key={key(item)}>
      <Pressable style={s.grow} onPress={() => choose(item)}>
        <Text style={s.title}>{item.name}</Text>
        <Text style={s.hint}>{key(item)}</Text>
      </Pressable>
      <Pressable style={s.chip} onPress={() => change(old => ({ ...old,
        [field]: old[field].filter(p => key(p) !== key(item)) }))}><Text style={s.remove}>削除</Text></Pressable>
    </View>)}
    {history && items.length > 0 && <Pressable style={s.chip} onPress={() =>
      Alert.alert('履歴をすべて削除しますか？', undefined, [
        { text: 'キャンセル', style: 'cancel' },
        { text: '削除', style: 'destructive', onPress: () => change(old => ({ ...old, history: [] })) },
      ])}><Text style={s.remove}>履歴をすべて削除</Text></Pressable>}
  </ScrollView>;
}

const s = StyleSheet.create({
  list: { padding: 18, gap: 14 },
  grow: { flex: 1 },
  row: { flexDirection: 'row', gap: 8, alignItems: 'center' },
  line: { paddingVertical: 12, borderBottomColor: '#dce4ed', borderBottomWidth: StyleSheet.hairlineWidth },
  input: { flex: 1, padding: 11, borderRadius: 12, backgroundColor: 'white', color: '#142a43', fontSize: 16 },
  map: { height: 290, width: '100%', borderRadius: 18, overflow: 'hidden' },
  toggle: { minHeight: 44, justifyContent: 'center' },
  chip: { minHeight: 44, paddingHorizontal: 13, justifyContent: 'center', alignItems: 'center', backgroundColor: '#e0ebfa', borderRadius: 12 },
  title: { color: '#152e49', fontSize: 17, fontWeight: '600' },
  hint: { color: '#52647a', fontSize: 14, lineHeight: 20 },
  link: { color: '#0859ae', fontSize: 15, fontWeight: '600' },
  send: { backgroundColor: '#095dcc', padding: 14, alignItems: 'center', borderRadius: 14 },
  white: { fontWeight: '700', fontSize: 17, color: 'white' },
  dim: { opacity: 0.45 },
  remove: { color: '#ac342e', fontWeight: '600' },
});
