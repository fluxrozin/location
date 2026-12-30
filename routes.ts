import { validPoint } from './places';
import type { Point } from './simulator';

export const modes = { once: '片道', roundTrip: '往復', loop: 'ループ' } as const;
export type Playback = keyof typeof modes;
export type Plan = { points: Point[]; speed: number; mode: Playback };
export type SavedRoute = Plan & { name: string };
export const maxRoutes = 20;

function distance(a: Point, b: Point) {
  const k = Math.PI / 180;
  const x = Math.sin((a.latitude - b.latitude) * k / 2);
  const y = Math.sin((a.longitude - b.longitude) * k / 2);
  const h = x * x + Math.cos(a.latitude * k) * Math.cos(b.latitude * k) * y * y;
  return 12742017.6 * Math.asin(Math.sqrt(Math.min(1, Math.max(0, h))));
}

export function routeLength(points: Point[], mode: Playback) {
  if (points.length < 2) return 0;
  let meters = 0;
  for (let i = 1; i < points.length; i++) meters += distance(points[i - 1], points[i]);
  if (mode === 'loop') return meters + distance(points[points.length - 1], points[0]);
  return mode === 'roundTrip' ? meters * 2 : meters;
}

export function validSpeed(speed: number) {
  return Number.isFinite(speed) && speed >= 0.1 && speed <= 300;
}

export function validPlan({ points, speed, mode }: Plan) {
  return validSpeed(speed) && Object.keys(modes).includes(mode) && Array.isArray(points) &&
    points.length >= 2 && points.length <= 5000 && points.every(validPoint) && routeLength(points, mode) >= 0.001;
}

export function decodeRoutes(raw: string | null): SavedRoute[] {
  if (raw === '') return [];
  if (!raw) throw Error('read');
  const list = JSON.parse(raw);
  if (!Array.isArray(list) || list.length > maxRoutes) throw Error('invalid');
  const names = new Set<string>();
  return list.map(item => {
    if (!item || typeof item.name !== 'string' || !item.name.trim() || item.name.length > 40 ||
        names.has(item.name) || !validPlan(item)) throw Error('invalid');
    names.add(item.name);
    const { name, speed, mode, points } = item as SavedRoute;
    return { name, speed, mode, points: points.map(({ latitude, longitude }) => ({ latitude, longitude })) };
  });
}

export function formatDistance(meters: number) {
  return meters < 1000 ? Math.round(meters) + ' m' : (meters / 1000).toFixed(2) + ' km';
}

export function estimate(meters: number, speed: number, now: number) {
  if (!validSpeed(speed) || !Number.isFinite(meters) || meters <= 0) return null;
  const seconds = Math.ceil(meters * 3.6 / speed);
  const end = new Date(now + seconds * 1000);
  const pad = (n: number) => String(n).padStart(2, '0');
  const date = seconds >= 86400 || new Date(now).getDate() !== end.getDate()
    ? (end.getMonth() + 1) + '/' + end.getDate() + ' ' : '';
  return { seconds, duration: (seconds >= 3600 ? Math.floor(seconds / 3600) + '時間' : '') +
      Math.floor(seconds / 60) % 60 + '分' + seconds % 60 + '秒',
    arrival: date + pad(end.getHours()) + ':' + pad(end.getMinutes()) + ':' + pad(end.getSeconds()) };
}
