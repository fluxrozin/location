import { validPoint } from './places';
import { validPlan, validSpeed, type Plan, type Playback } from './routes';
export { validPlan, type Plan } from './routes';

export type Point = { latitude: number; longitude: number };
export const stations = {
  東京駅: { latitude: 35.681236, longitude: 139.767125 },
  大阪駅: { latitude: 34.702485, longitude: 135.495951 },
} as const;
export const holdOptions = [5, 30, 60, 180] as const;
export type HoldMinutes = typeof holdOptions[number];
export type Hold = { minutes: HoldMinutes; autoClear: boolean };
export type State = 'disconnected' | 'ready' | 'active' | 'unknown' | 'error';
export type Route = 'direct' | 'vpn';
export type Status = { state: State; message: string;
  walking?: 'playing' | 'paused';
  walkSteps?: string;
  walkMeters?: string;
  walkNote?: string;
  walkHeading?: string;
  walkAccuracy?: string;
  movement?: 'playing' | 'paused';
  moveLat?: string;
  moveLon?: string;
  mode?: Playback;
  kmh?: string;
  remainingMeters?: string;
  totalMeters?: string;
  lap?: string;
  pointCount?: string;
  meters?: string;
  waypoint?: string;
  pairing?: 'empty' | 'stored' | 'unavailable';
  fingerprint?: string;
  route?: Route;
  trial?: string;
  trialMode?: 'hold' | 'diagnostic';
  trialEnding?: string;
  remainingSeconds?: string;
  trialState?: 'idle' | 'waiting' | 'running';
  sentAt?: string;
  backgroundAt?: string;
  foregroundAt?: string;
  checkedAt?: string;
  replyAt?: string;
  lostAt?: string;
  clearStartedAt?: string;
  clearedAt?: string;
  confirmedAt?: string;
  health?: 'replied' | 'inconclusive' | 'closed';
  directResult?: string;
  vpnResult?: string;
};
export function recoveryHint(status: Status): string | undefined {
  if (status.state !== 'unknown') return;
  if (status.pairing === 'unavailable') return 'iPhoneのロックを解除し、状態を再確認してください。';
  if (status.pairing !== 'stored' || status.fingerprint) return '「接続」でペアリング状態を確認してください。';
  return status.route === 'vpn'
    ? 'Wi-FiとClash Miの接続を確認し、「再接続して解除」を押してください。'
    : 'Wi-Fiを確認し、「再接続して解除」を押してください。';
}

export interface Simulator {
  prepareWalking?(): Promise<string>;
  startWalking?(point: Point, minutes: number, autoClear: boolean): Promise<void>;
  pauseWalking?(): Promise<void>;
  resumeWalking?(): Promise<void>;
  walkOrigin?(): Promise<Partial<Point>>;
  cancelWalkOrigin?(): Promise<void>;
  pickGPX?(): Promise<Point[]>;
  startMovement?(points: Point[], speed: number, mode: Playback, minutes: number, autoClear: boolean): Promise<void>;
  changeSpeed?(speed: number): Promise<void>;
  pauseMovement?(): Promise<void>;
  resumeMovement?(): Promise<void>;
  selectRoute?(route: Route): Promise<void>;
  addListener?(name: 'onProgress', listener: (event: { stage: string }) => void): { remove(): void };
  startHold?(minutes: HoldMinutes, autoClear: boolean): Promise<void>;
  setTimedLocation?(point: Point, minutes: HoldMinutes, autoClear: boolean): Promise<boolean | void>;
  startTrial?(minutes: 5 | 30): Promise<void>;
  confirmReturn?(): Promise<void>;
  stopTrial?(): Promise<void>;
  setAwake?(enabled: boolean): Promise<void>;
  checkDVT?(): Promise<void>;
  resetTimeline?(): Promise<void>;
  resumeSession?(): Promise<void>;
  diagnose?(): Promise<void>;
  prepareImport?(): Promise<void>;
  finishImport?(): Promise<void>;
  cancelImport?(): Promise<void>;
  removePairing?(): Promise<void>;
  getStatus(): Promise<Status>;
  connect(): Promise<void>;
  setLocation?(point: Point): Promise<boolean | void>;
  clearLocation?(): Promise<void>;
  disconnect(): Promise<void>;
}

export function parsePoint(lat: string, lon: string): Point | null {
  const decimal = /^[+-]?(?:\d+(?:\.\d*)?|\.\d+)$/;
  if (![lat, lon].every(s => decimal.test(s.trim()))) return null;
  const latitude = Number(lat), longitude = Number(lon);
  return Math.abs(latitude) <= 90 && Math.abs(longitude) <= 180
    ? { latitude, longitude } : null;
}

export class Mock implements Simulator {
  private status: Status = { state: 'disconnected', message: '操作を選んでください' };
  async getStatus() { return this.status; }
  async connect() {
    if (this.status.state !== 'active')
      this.status = { state: 'ready', message: 'モックに接続しました' };
  }
  async setLocation(point: Point) {
    this.status = { state: 'active', message: `モック設定済み · ${point.latitude}, ${point.longitude}` };
  }
  async clearLocation() {
    this.status = { state: 'ready', message: this.status.state === 'active'
      ? 'モック設定を解除しました' : 'モック設定はありません' };
  }
  async disconnect() {
    this.status = { state: 'disconnected', message: 'モックを終了しました' };
  }
}

type PairAction = 'prepareImport' | 'finishImport' | 'cancelImport' | 'removePairing';
export type Action = { walkFrom: Point } | 'pauseWalking' | 'resumeWalking' | PairAction | 'changeSpeed' | 'startMovement' | 'pauseMovement' | 'resumeMovement' | Route | 'startHold' | 'startTrial' | 'startLongTrial' | 'confirmReturn' | 'stopTrial' | 'probe' | 'resetTimeline' | 'diagnose' | 'resume' | 'refresh' | 'connect' | 'clear' | 'disconnect' | Point;

export class Controller {
  busy = false;
  constructor(private service: Simulator) {}

  async run(action: Action, hold?: Hold, plan?: Plan): Promise<(Status & { pointSent?: boolean }) | undefined> {
    if (this.busy) return;
    this.busy = true;
    let before: Status | undefined;
    try {
      before = await this.service.getStatus();
      const testing = before.trialState === 'waiting' || before.trialState === 'running';
      if (hold && (!holdOptions.includes(hold.minutes) || typeof hold.autoClear !== 'boolean')) return before;
      if (action === 'pauseWalking' || action === 'resumeWalking') {
        if (before.walking !== (action === 'pauseWalking' ? 'playing' : 'paused')) return before;
        await this.service[action]?.();
        return await this.service.getStatus();
      }
      if (typeof action === 'object' && 'walkFrom' in action) {
        if (testing || before.walking || before.movement || before.fingerprint || before.pairing !== 'stored' ||
            !validPoint(action.walkFrom) || !['ready', 'disconnected'].includes(before.state) ||
            !this.service.prepareWalking || !this.service.startWalking) return before;
        const reason = await this.service.prepareWalking();
        if (reason) return { ...before, message: reason };
        if (before.state === 'disconnected') await this.service.connect();
        const ready = await this.service.getStatus();
        if (ready.state !== 'ready' || ready.pairing !== 'stored' || ready.fingerprint) return ready;
        await this.service.startWalking(action.walkFrom, hold?.minutes ?? 0, hold?.autoClear ?? false);
        return await this.service.getStatus();
      }
      if (before.walking && (typeof action === 'object' ||
          ['startMovement', 'startHold', 'startTrial', 'startLongTrial'].includes(action))) return before;
      if (action === 'changeSpeed') {
        if (!before.movement || before.state !== 'active' || !plan || !validSpeed(plan.speed) ||
            !this.service.changeSpeed) return before;
        await this.service.changeSpeed(plan.speed);
        return await this.service.getStatus();
      }
      if (action === 'pauseMovement' || action === 'resumeMovement') {
        if (before.movement !== (action === 'pauseMovement' ? 'playing' : 'paused')) return before;
        await this.service[action]?.();
        return await this.service.getStatus();
      }
      if (before.movement && (typeof action === 'object' ||
          ['startMovement', 'startHold', 'startTrial', 'startLongTrial'].includes(action))) return before;
      if (action === 'startMovement') {
        if (testing || before.fingerprint || before.pairing !== 'stored' || !plan || !validPlan(plan) ||
            !this.service.startMovement || !['ready', 'active', 'disconnected'].includes(before.state)) return before;
        if (before.state === 'disconnected') {
          await this.service.connect();
          const connected = await this.service.getStatus();
          if (connected.state !== 'ready') return connected;
        }
        await this.service.startMovement(plan.points, plan.speed, plan.mode, hold?.minutes ?? 0, hold?.autoClear ?? false);
        return await this.service.getStatus();
      }
      if (action === 'startHold') {
        if (!hold || !this.service.startHold || testing || before.state !== 'active' ||
            before.pairing !== 'stored') return before;
        await this.service.startHold(hold.minutes, hold.autoClear);
        return await this.service.getStatus();
      }
      if (action === 'confirmReturn') {
        if (!before.clearedAt || before.confirmedAt || !this.service.confirmReturn ||
            !['ready', 'disconnected'].includes(before.state)) return before;
        await this.service.confirmReturn();
        return await this.service.getStatus();
      }
      if (action === 'startTrial' || action === 'startLongTrial') {
        if (!this.service.startTrial || testing || before.state !== 'active' ||
            before.pairing !== 'stored') return before;
        await this.service.startTrial(action === 'startTrial' ? 5 : 30);
        return await this.service.getStatus();
      }
      if (action === 'stopTrial') {
        if (!testing || before.trialMode === 'hold' || !this.service.stopTrial) return before;
        await this.service.stopTrial();
        return await this.service.getStatus();
      }
      if (testing && (typeof action === 'object' || action === 'probe' || action === 'resetTimeline')) return before;
      if (action === 'probe') {
        if (before.state !== 'active' || !this.service.checkDVT) return before;
        await this.service.checkDVT();
        return await this.service.getStatus();
      }
      if (action === 'resetTimeline') {
        await this.service.resetTimeline?.();
        return await this.service.getStatus();
      }
      if (action === 'resume') {
        if (before.state !== 'active' || !this.service.resumeSession) return before;
        await this.service.resumeSession();
        return await this.service.getStatus();
      }
      if (action === 'refresh') return before;
      if (action === 'direct' || action === 'vpn') {
        if (!this.service.selectRoute || !['disconnected', 'unknown'].includes(before.state) || before.fingerprint) return before;
        await this.service.selectRoute(action);
      } else if (action === 'prepareImport' || action === 'finishImport' ||
          action === 'cancelImport' || action === 'removePairing') {
        if (before.state !== 'disconnected' || !this.service[action]) return before;
        if (action === 'prepareImport' && (before.pairing !== 'empty' || before.fingerprint)) return before;
        if ((action === 'finishImport' || action === 'cancelImport') && !before.fingerprint) return before;
        if (action === 'removePairing' && before.pairing !== 'stored') return before;
        await this.service[action]();
      } else if (action === 'diagnose') {
        if (before.fingerprint || !this.service.diagnose || !['disconnected', 'unknown'].includes(before.state)) return before;
        await this.service.diagnose();
      } else if (action === 'disconnect') {
        await this.service.disconnect();
      } else {
        if (before.fingerprint) return { ...before, message: 'USB取込を完了するか中止してください' };
        if (before.pairing && before.pairing !== 'stored')
          return { ...before, message: 'ペアリング情報を確認できません。ロック解除と取込状態を確認してください' };
        if (action === 'clear' && !this.service.clearLocation)
          return { ...before, message: '解除機能を利用できません。アプリの版を確認してください' };
        if (typeof action === 'object' && hold && (!this.service.setTimedLocation || before.pairing !== 'stored')) return before;
        if (typeof action === 'object' && (!Number.isFinite(action.latitude) ||
            !Number.isFinite(action.longitude) || Math.abs(action.latitude) > 90 ||
            Math.abs(action.longitude) > 180 || !this.service.setLocation)) return before;
        if (before.pairing && before.state === 'unknown') {
          if (action === 'clear') await this.service.clearLocation?.();
          return await this.service.getStatus();
        }
        if (!['ready', 'active'].includes(before.state)) {
          await this.service.connect();
          const connected = await this.service.getStatus();
          if (!['ready', 'active'].includes(connected.state)) return connected;
        }
        if (action === 'clear') await this.service.clearLocation?.();
        if (typeof action === 'object') {
          const sent = hold
            ? await this.service.setTimedLocation?.(action, hold.minutes, hold.autoClear)
            : await this.service.setLocation?.(action);
          const after = await this.service.getStatus();
          return sent === true && after.state === 'active' ? { ...after, pointSent: true } : after;
        }
      }
      return await this.service.getStatus();
    } catch {
      if (action === 'diagnose') return { state: 'disconnected', ...before, message: '診断に失敗しました。再試行してください。' };
      return { ...before, state: 'unknown', message: '通信に失敗しました。再確認し、必要なら再接続して解除してください。' };
    } finally {
      this.busy = false;
    }
  }
}

export function elapsed(sentAt: string, now: number): string {
  const total = Math.max(0, Math.floor((now - Number(sentAt)) / 1000));
  return [Math.floor(total / 3600), Math.floor(total / 60) % 60, total % 60]
    .map(n => String(n).padStart(2, '0')).join(':');
}
