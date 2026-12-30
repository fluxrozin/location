import { useEffect, useRef, useState } from 'react';
import { Alert } from 'react-native';
import { decodeRoutes, type SavedRoute } from './routes';

export interface RouteStorage {
  loadRoutes(): Promise<string | null>;
  saveRoutes(raw: string): Promise<boolean>;
}

export function useRoutes(storage: RouteStorage | null) {
  const [routes, setRoutes] = useState<SavedRoute[]>([]);
  const [state, setState] = useState<'loading' | 'ready' | 'saving' | 'error'>('loading');
  const writing = useRef(false);
  useEffect(() => {
    if (!storage) return;
    let mounted = true;
    storage.loadRoutes().then(raw => {
      if (!mounted) return;
      setRoutes(decodeRoutes(raw));
      setState('ready');
    }).catch(() => { if (mounted) setState('error'); });
    return () => { mounted = false; };
  }, [storage]);

  async function write(next: SavedRoute[]) {
    if (writing.current || !storage || state !== 'ready') return;
    writing.current = true;
    setState('saving');
    try {
      const raw = JSON.stringify(next);
      const clean = decodeRoutes(raw);
      if (!await storage.saveRoutes(JSON.stringify(clean))) throw Error('write');
      setRoutes(clean);
    } catch {
      Alert.alert('ルートを保存できませんでした', 'ロック状態と空き容量を確認してください。');
    } finally {
      writing.current = false;
      setState('ready');
    }
  }
  return { routes, state, write };
}
