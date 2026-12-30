import { useEffect, useRef, useState } from 'react';
import { Alert } from 'react-native';
import { decodeLibrary, emptyLibrary, type Library } from './places';

export interface PlaceStorage {
  loadPlaces(): Promise<string | null>;
  savePlaces(raw: string): Promise<boolean>;
}

export function usePlaces(storage: PlaceStorage | null) {
  const [library, setLibrary] = useState(emptyLibrary);
  const [loaded, setLoaded] = useState(!storage);
  const [error, setError] = useState(false);
  const current = useRef<Library | null>(storage ? null : emptyLibrary);
  const writes = useRef(Promise.resolve());

  useEffect(() => {
    if (!storage) return;
    let mounted = true;
    storage.loadPlaces().then(raw => {
      if (!mounted) return;
      current.current = decodeLibrary(raw);
      setLibrary(current.current);
      setLoaded(true);
    }).catch(() => { if (mounted) setError(true); });
    return () => { mounted = false; };
  }, [storage]);

  function change(update: (previous: Library) => Library) {
    writes.current = writes.current.then(async () => {
      if (!current.current) return;
      const next = update(current.current);
      if (next === current.current) return;
      if (storage && !await storage.savePlaces(JSON.stringify(next))) throw Error('write');
      current.current = next;
      setLibrary(next);
    }).catch(() => Alert.alert('保存できませんでした', '端末のロックと空き容量を確認してください。'));
  }
  return { library, loaded, error, change };
}
