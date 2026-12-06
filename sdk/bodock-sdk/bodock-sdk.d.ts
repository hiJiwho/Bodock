/**
 * Bo-dock Third-Party Module SDK v0.7.0.0 — TypeScript Definitions
 * Provides full VS Code IntelliSense for HTML/JS & RFW Bo-dock modules.
 */

export type BodockLayer = 'sysmod' | 'firstmod' | 'secondmod';

export type BodockRole = 'class' | 'teacher' | 'student';

export type BodockPresentationMode = 'modal' | 'fullScreen';

export interface BodockUiSpec {
  /** Optional home-screen widget RFW layout file (e.g. "widget.rfwtxt"). */
  widget?: string;
  /** Main RFW application layout file (e.g. "main.rfwtxt" or "app.rfwtxt"). */
  app?: string;
  /** Default horizontal grid span on the Bo-dock home screen. */
  defaultSpanX?: number;
  /** Default vertical grid span on the Bo-dock home screen. */
  defaultSpanY?: number;
}

export interface BodockDeveloper {
  /** Developer display name or organization. */
  name: string;
  /** Optional GitHub handle (e.g. "@username"). */
  github?: string;
  /** Optional contact email or homepage URL. */
  contact?: string;
  url?: string;
}

export interface BodockManifest {
  /** Unique kebab-case module identifier (e.g. "ext-study-timer"). */
  id: string;
  /** Human-readable display name shown in Bo-dock Store and launcher. */
  name: string;
  /** Semantic version string (e.g. "0.7.0.0"). */
  version: string;
  /** Bo-dock microkernel layer. Third-party modules use "secondmod". */
  layer: BodockLayer;
  /** Store category (e.g. "tools", "classroom", "web", "productivity"). */
  category?: string;
  /** Short Korean or English summary of what the module does. */
  description?: string;
  /** Entry point file ("index.html" for web modules, "logic.js" for RFW modules). */
  entry?: string;
  /** Optional RFW UI layout specification. */
  ui?: BodockUiSpec;
  /** Optional URL for URL-only NW.js style web app modules. */
  url?: string;
  /** Material icon identifier (e.g. "widgets", "schedule", "restaurant"). */
  icon?: string;
  /** Hex accent color (e.g. "#3B82F6"). */
  accentColor?: string;
  /** Requested Bo-dock kernel permissions (e.g. ["sys.fs", "sys.ipc"]). */
  permissions: string[];
  /** Supported user roles. Defaults to ["class", "teacher", "student"]. */
  roles?: BodockRole[];
  /** Author / developer metadata. */
  developer: BodockDeveloper | string;
  /** Launch window presentation mode ("modal" or "fullScreen"). */
  presentation: BodockPresentationMode;
}

export interface SchoolProfile {
  schoolId: string;
  schoolName: string;
  grade: number;
  classNo: number;
  role: BodockRole | string;
  schoolKind?: string;
  atptCode?: string;
  sdSchulCode?: string;
}

export interface TimetablePeriod {
  period: number;
  subject: string;
  teacher?: string;
  room?: string;
  changed?: boolean;
}

export interface TimetableOptions {
  /** Week offset from the current week (0 = this week, 1 = next week). */
  offset?: number;
  grade?: number;
  classNo?: number;
  /** Weekday number (1 = Mon .. 5 = Fri). */
  weekday?: number;
}

export interface TimetableResult {
  grade: number;
  classNo: number;
  weekday: number;
  isWeekend: boolean;
  offset?: number;
  schoolName: string;
  comciganCode?: number;
  schoolKind?: string;
  periods: TimetablePeriod[];
  days: TimetablePeriod[][];
  origin: 'comcigan' | 'neis' | 'cache' | 'fallback' | 'mock' | string;
  source?: string;
  updatedAt?: number;
}

export interface MealOptions {
  /** Day offset from today (0 = today, 1 = tomorrow, -1 = yesterday). */
  offsetDays?: number;
  /** Optional explicit YYYYMMDD date string. */
  ymd?: string;
}

export interface MealResult {
  ymd: string;
  requestedYmd: string;
  isExactDate: boolean;
  dateLabel: string;
  offsetDays: number;
  schoolName: string;
  dishes: string[];
  calories: string;
  origin: 'neis' | 'cache' | 'fallback' | 'mock' | string;
  updatedAt?: number;
}

export interface BodockSDK {
  /** SDK semantic version ("0.7.0.0"). */
  readonly version: string;
  /** True when running inside the Bo-dock native runtime; false in Local Dev Mock Mode. */
  readonly isNative: boolean;

  school: {
    /** Fetches the active Bo-dock school & classroom profile. */
    getProfile(): Promise<SchoolProfile>;
  };

  neis: {
    /** Fetches class timetable via Bo-dock's sys-neis IPC service. */
    getTimetable(options?: TimetableOptions): Promise<TimetableResult>;
    /** Fetches school lunch menu via Bo-dock's sys-neis IPC service. */
    getMeal(options?: MealOptions): Promise<MealResult>;
  };

  kv: {
    /** Reads a JSON-serialized value from the module's sandboxed KV store. */
    get<T = unknown>(key: string): Promise<T | null>;
    /** Persists a JSON-serializable value to the module's sandboxed KV store. */
    set<T = unknown>(key: string, value: T): Promise<void>;
    /** Removes a key from the module's sandboxed KV store. */
    remove(key: string): Promise<void>;
  };

  ui: {
    /** Displays a non-blocking toast notification. */
    toast(message: string): Promise<void>;
    /** Launches another installed Bo-dock module by ID with optional params. */
    openModule(moduleId: string, params?: Record<string, unknown>): Promise<void>;
    /** Requests closing the current module modal or view. */
    close(): Promise<void>;
  };

  ipc: {
    /** Invokes an arbitrary Bo-dock Layer 1A IPC service method. */
    call<T = unknown>(
      service: string,
      method: string,
      params?: Record<string, unknown>
    ): Promise<T>;
  };
}

declare const BodockSDK: BodockSDK;
export default BodockSDK;

declare global {
  interface Window {
    BodockSDK: BodockSDK;
    BodockBridge?: Record<string, unknown>;
    __BODOCK_MODULE_ID__?: string;
  }

  // eslint-disable-next-line no-var
  var BodockSDK: BodockSDK;
}
