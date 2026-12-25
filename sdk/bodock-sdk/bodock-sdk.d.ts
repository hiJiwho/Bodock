/**
 * Bo-dock Third-Party Module SDK v2.0.0 — TypeScript Definitions
 * 4-Tier Public WebView Sandbox API (webview.sys.BDM)
 */

export type BodockTier = 'system' | 'first' | 'second' | 'third';

export type BodockMode = 'classroom' | 'teacher' | 'student';

export type BodockPresentationMode = 'modal' | 'fullScreen' | 'panel';

export type BodockSafePermission = 'storage' | 'theme' | 'toast';

export type BodockPublicApiPermission = 'school' | 'neis' | 'timetable' | 'kv';

export type BodockThirdPartyPermission =
  | BodockSafePermission
  | BodockPublicApiPermission;

export type BodockWidgetSizeClass = 'micro' | 'small' | 'medium' | 'large';

export interface BodockWidgetSpec {
  /** Whether this module provides a Home Screen Widget. FORBIDDEN on tier "system". */
  enabled: boolean;
  /** Optional widget HTML entry (e.g. "widget.html"). Falls back to entry + "?mode=widget". */
  entry?: string;
  defaultSpanX?: number;
  defaultSpanY?: number;
  minSpanX?: number;
  minSpanY?: number;
  maxSpanX?: number;
  maxSpanY?: number;
  /** Periodic refresh interval in seconds (0 = manual only). */
  refreshSec?: number;
}

export interface BodockWidgetItem {
  /** Unique widget identifier within this module (e.g. "mini", "default"). */
  id: string;
  /** Display name shown in the Bo-dock widget picker. */
  name: string;
  /** Widget entry path, optionally with query params (e.g. "widget.html" or "index.html?widget=mini"). */
  entry?: string;
  defaultSpanX?: number;
  defaultSpanY?: number;
  minSpanX?: number;
  minSpanY?: number;
  maxSpanX?: number;
  maxSpanY?: number;
  refreshSec?: number;
}

export interface BodockWidgetSize {
  spanX: number;
  spanY: number;
  sizeClass: BodockWidgetSizeClass;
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
  /** Unique prefix-free kebab-case module identifier (e.g. "classroom-poll"). */
  id: string;
  /** Human-readable display name shown in Bo-dock Store and launcher. */
  name: string;
  /** Semantic version string (e.g. "1.0.0"). */
  version: string;
  /** 4-tier module classification. External web modules MUST use "third". */
  tier: BodockTier;
  /** Package format ("web.BDM" for third-party web modules). */
  format?: 'sys.BDM' | 'flutter.BDM' | 'web.BDM';
  /** Store category (e.g. "tools", "classroom", "web", "productivity"). */
  category?: string;
  /** Short Korean or English summary of what the module does. */
  description?: string;
  /** HTML entry file (e.g. "index.html") for bundled web modules. */
  entry?: string;
  /** External HTTPS URL for URL-only web modules. */
  url?: string;
  /** Material icon identifier (e.g. "widgets", "schedule", "restaurant"). */
  icon?: string;
  /** Hex accent color (e.g. "#3B82F6"). */
  accentColor?: string;
  /** Requested public permissions (e.g. ["storage", "theme", "toast", "school"]). */
  permissions: BodockThirdPartyPermission[] | string[];
  /** Supported Bo-dock runtime modes. */
  modes?: BodockMode[];
  /** Author / developer metadata. */
  developer: BodockDeveloper | string;
  /** Launch window presentation mode ("modal", "fullScreen", or "panel"). */
  presentation?: BodockPresentationMode;
  /** Optional Home Screen Widget specification (allowed for first, second, third tiers; forbidden for system). */
  widget?: BodockWidgetSpec;
  /** Optional list of multiple Home Screen Widgets provided by this module (forbidden for system). */
  widgets?: BodockWidgetItem[];
}

export interface SchoolProfile {
  schoolId: string;
  schoolName: string;
  grade: number;
  classNo: number;
  mode: BodockMode | string;
  role?: string;
  schoolKind?: string;
  atptCode?: string;
  sdSchulCode?: string;
  roomId?: string;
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
  allergies?: string[];
  origin: 'neis' | 'cache' | 'fallback' | 'mock' | string;
  updatedAt?: number;
}

export interface MonthMealsOptions {
  /** 4-digit year (defaults to current year). */
  year?: number;
  /** 1-based month 1..12 (defaults to current month). */
  month?: number;
}

export interface MonthMealsResult {
  year: number;
  month: number;
  schoolName: string;
  days: MealResult[];
  origin: 'neis' | 'cache' | 'mock' | string;
  updatedAt?: number;
}

export interface ScheduleOptions {
  /** 4-digit year (defaults to current year). */
  year?: number;
  /** 1-based month 1..12 (defaults to current month). */
  month?: number;
}

export interface AcademicEvent {
  ymd: string;
  title: string;
  gradeScopes?: number[];
  isHoliday?: boolean;
}

export interface ScheduleResult {
  year: number;
  month: number;
  schoolName: string;
  events: AcademicEvent[];
  origin: 'neis' | 'cache' | 'mock' | string;
  updatedAt?: number;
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

export interface TimetableDayResult {
  grade: number;
  classNo: number;
  weekday: number;
  isWeekend: boolean;
  schoolName: string;
  periods: TimetablePeriod[];
  origin: 'comcigan' | 'neis' | 'cache' | 'mock' | string;
  updatedAt?: number;
}

export interface TimetableWeekResult extends TimetableDayResult {
  offset: number;
  days: TimetablePeriod[][];
}

export interface BodockTheme {
  mode: 'dark' | 'light';
  accentColor: string;
  backgroundColor: string;
  surfaceColor: string;
  cardColor: string;
  textColor: string;
  mutedTextColor: string;
  borderColor: string;
}

export interface BodockSDK {
  /** SDK semantic version ("2.0.0"). */
  readonly version: string;
  /** True when running inside Bo-dock webview.sys.BDM; false in Local Dev Mock Mode. */
  readonly isNative: boolean;

  school: {
    /** Fetches the active Bo-dock school & classroom profile. Requires permission: "school". */
    getProfile(): Promise<SchoolProfile>;
  };

  neis: {
    /** Fetches daily school meal menu. Requires permission: "neis". */
    getMeal(options?: MealOptions): Promise<MealResult>;
    /** Fetches monthly school meals. Requires permission: "neis". */
    getMonthMeals(options?: MonthMealsOptions): Promise<MonthMealsResult>;
    /** Fetches NEIS academic schedule events. Requires permission: "neis". */
    getSchedule(options?: ScheduleOptions): Promise<ScheduleResult>;
  };

  timetable: {
    /** Fetches today's class timetable. Requires permission: "timetable". */
    getToday(options?: TimetableOptions): Promise<TimetableDayResult>;
    /** Fetches full weekly (Mon-Fri) timetable. Requires permission: "timetable". */
    getWeek(options?: TimetableOptions): Promise<TimetableWeekResult>;
  };

  kv: {
    /** Reads a JSON-serialized value from the module's sandboxed KV store. Requires permission: "kv". */
    get<T = unknown>(key: string): Promise<T | null>;
    /** Persists a JSON-serializable value to the module's sandboxed KV store. Requires permission: "kv". */
    set<T = unknown>(key: string, value: T): Promise<void>;
    /** Removes a key from the module's sandboxed KV store. Requires permission: "kv". */
    remove(key: string): Promise<void>;
  };

  toast: {
    /** Displays a non-blocking toast notification. Safe permission: "toast". */
    show(message: string): Promise<void>;
  };

  theme: {
    /** Returns the active Bo-dock theme palette. Safe permission: "theme". */
    get(): Promise<BodockTheme>;
  };

  storage: {
    /** Reads a value from module-scoped local storage. Safe permission: "storage". */
    get<T = unknown>(key: string): Promise<T | null>;
    /** Writes a value to module-scoped local storage. Safe permission: "storage". */
    set<T = unknown>(key: string, value: T): Promise<void>;
    /** Removes a key from module-scoped local storage. Safe permission: "storage". */
    remove(key: string): Promise<void>;
    /** Clears all keys owned by this module in local storage. Safe permission: "storage". */
    clear(): Promise<void>;
  };

  /** Home Screen Widget runtime API (for First/Second/Third-party widgets). */
  widget: {
    /** Active widget identifier from ?widget=<id> (defaults to "default"). */
    readonly id: string;
    /** True when rendered inside a Bo-dock Home Screen Widget slot (or ?bodock_mode=widget). */
    readonly isWidgetMode: boolean;
    /** Returns the current widget grid span and responsive sizeClass. */
    getSize(): BodockWidgetSize;
    /** Registers a callback invoked when the widget is resized. Returns an unsubscribe function. */
    onResize(listener: (size: BodockWidgetSize) => void): () => void;
    /** Opens this module's full application view with optional params. */
    openApp(params?: Record<string, unknown>): Promise<void>;
    /** Requests an immediate widget data/UI refresh. */
    requestRefresh(): Promise<void>;
  };

  /** Safe external link / deep-link helpers. */
  os: {
    openUrl(url: string): Promise<boolean>;
    openDeepLink(url: string, fallbackUrl?: string): Promise<boolean>;
  };

  /** Backward-compatible UI helpers (delegates to toast.show). */
  ui: {
    toast(message: string): Promise<void>;
    close(): Promise<void>;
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
