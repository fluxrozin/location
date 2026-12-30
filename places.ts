import type { Point } from './simulator';

export type Place = Point & { name: string };
export type Match = Place & { address: string };
export type Library = { favorites: Place[]; history: Place[]; recording: boolean };
export const emptyLibrary: Library = { favorites: [], history: [], recording: true };

export function validPoint(p: Point) {
  return Number.isFinite(p?.latitude) && Math.abs(p.latitude) <= 90 &&
    Number.isFinite(p.longitude) && Math.abs(p.longitude) <= 180;
}

export function place(p: Point, name: string): Place {
  return { latitude: +p.latitude.toFixed(6), longitude: +p.longitude.toFixed(6),
    name: name.trim().slice(0, 80) || '選択地点' };
}

export function key(p: Point) {
  return p.latitude.toFixed(6) + ', ' + p.longitude.toFixed(6);
}

export function addPlace(list: Place[], item: Place, limit: number) {
  return [item, ...list.filter(p => key(p) !== key(item))].slice(0, limit);
}

export function record(library: Library, item: Place): Library {
  if (!library.recording || !validPoint(item)) return library;
  return { ...library, history: addPlace(library.history, item, 30) };
}

// Never silently overwrite an unreadable or incompatible file.
export function decodeLibrary(raw: string | null): Library {
  if (raw === '') return emptyLibrary;
  if (!raw) throw Error('read');
  const value = JSON.parse(raw);
  function list(items: Place[], max: number) {
    if (!Array.isArray(items) || items.length > max ||
        items.some(p => !validPoint(p) || typeof p.name !== 'string')) throw Error('invalid');
    return items.map(p => place(p, p.name));
  }
  if (typeof value?.recording !== 'boolean') throw Error('invalid');
  return { recording: value.recording, favorites: list(value.favorites, 100), history: list(value.history, 30) };
}
