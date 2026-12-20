# Bo-dock 서드파티 모듈 개발자 SDK 가이드

> **SDK 버전**: 2.0.0 (`sdk/bodock-sdk/bodock-sdk.js`, `bodock-sdk.mjs`, `bodock-sdk.d.ts`, `bodock-cli.mjs`)  
> **최종 수정일**: 2026-12-19  
> **대상 독자**: Bo-dock 생태계용 HTML5 WebView(`second-layer`) 모듈 및 네이티브 RFW+JS 모듈을 개발하는 서드파티·커뮤니티 개발자

---

## 목차

1. [Bo-dock 3계층 마이크로커널 개요](#1-bo-dock-3계층-마이크로커널-개요)
2. [모듈 유형 선택: HTML5 WebView vs. 네이티브 RFW+JS](#2-모듈-유형-선택-html5-webview-vs-네이티브-rfwjs)
3. [`manifest.json` 전체 스키마 명세](#3-manifestjson-전체-스키마-명세)
4. [HTML5 WebView (`second-layer`) 모듈 제작하기](#4-html5-webview-second-layer-모듈-제작하기)
5. [네이티브 RFW+JS (`firstmod`) 모듈 제작하기](#5-네이티브-rfwjs-firstmod-모듈-제작하기)
6. [`BodockSDK` 전체 API 레퍼런스](#6-bodocksdk-전체-api-레퍼런스)
7. [권한 모델 (Permission Model)](#7-권한-모델-permission-model)
8. [`bodock-cli.mjs` 개발 도구 사용법](#8-bodock-climjs-개발-도구-사용법)
9. [로컬 개발 목(Mock) 모드](#9-로컬-개발-목mock-모드)
10. [Bo-dock Store 사이드로딩(Sideloading) 테스트](#10-bo-dock-store-사이드로딩sideloading-테스트)
11. [`Bodock-store` PR 제출 체크리스트](#11-bodock-store-pr-제출-체크리스트)
12. [트러블슈팅 및 모범 사례](#12-트러블슈팅-및-모범-사례)

---

## 1. Bo-dock 3계층 마이크로커널 개요

Bo-dock은 최소 기능의 **Layer 0 커널(`bodock_kernel`)** 위에 모든 기능을 핫스왑 가능한 `.bodock` 번들 모듈로 분리한 3계층 마이크로커널 아키텍처로 동작합니다.

| 계층 | 코드명 | 관리 주체 | 실행 엔진 | 배포 경로 |
| --- | --- | --- | --- | --- |
| **Layer 0** | `bodock_kernel` | 공식 코어 | Flutter 네이티브 런타임 + 4종 원시 Syscall (`sys.net`, `sys.fs`, `sys.os`, `sys.ipc`) | GitHub Releases / `bdo.web.app/kernel` |
| **Layer 1A** | `sysmod` | 공식 전용 (`@hiJiwho`) | 백그라운드 IPC 서비스 (`sys-school`, `sys-neis`, `sys-auth`, `sys-rtdb`, `sys-drive`, `second-layer` 등 11종) | `https://bdo.web.app/sysmod/registry.json` (자동 탑재, 스토어 비노출) |
| **Layer 1B** | `firstmod` | 공식 및 승인 파트너 | 네이티브 60fps **RFW(Remote Flutter Widgets) + JS** | `https://hijiwho.github.io/Bodock-store/registry.json` |
| **Layer 2** | `secondmod` | **누구나 PR 제출 가능** | `second-layer` 임베디드 WebView 호스트 (Android WebView · macOS/iOS WKWebView · Windows Edge WebView2) | `https://hijiwho.github.io/Bodock-store/registry.json` |

### `BodockSDK` 브리지 아키텍처

```mermaid
flowchart LR
    subgraph L2["Layer 2: HTML5 WebView 모듈 (second-layer)"]
        HTML["index.html / App JS"]
        SDK["BodockSDK (bodock-sdk.js, UMD/Global)"]
        HTML --> SDK
    end

    subgraph L0["Layer 0: Bo-dock Kernel"]
        BR["window.BodockBridge + 권한 검증기"]
        SYS["BodockSyscalls (sys.net / sys.fs / sys.os / sys.ipc)"]
        BR --> SYS
    end

    subgraph L1A["Layer 1A: 시스템 IPC 서비스"]
        SCH["sys-school"]
        NEIS["sys-neis"]
        AUTH["sys-auth / sys-rtdb / sys-drive"]
    end

    SDK -- "Promise RPC" --> BR
    SYS --> SCH
    SYS --> NEIS
    SYS --> AUTH
```

---

## 2. 모듈 유형 선택: HTML5 WebView vs. 네이티브 RFW+JS

서드파티 개발자는 프로젝트 성격에 따라 **HTML5 WebView (`second-layer`) 모듈**과 **네이티브 RFW+JS 모듈** 중 적합한 방식을 선택할 수 있습니다.

| 비교 항목 | HTML5 WebView (`secondmod` / `second-layer`) | 네이티브 RFW+JS (`firstmod`) |
| --- | --- | --- |
| **CLI 템플릿 타입** | `--type=web` (`templates/web-module`) | `--type=rfw` (`templates/rfw-module`) |
| **주 사용 대상** | 모든 서드파티·커뮤니티 개발자 (외부 PR 자동 심사 대상) | 60fps 네이티브 홈 위젯 및 고성능 교실 도구 개발자 |
| **기술 스택** | HTML5, CSS3, Vanilla JS / React / Vue / Svelte 등 표준 웹 기술 | Flutter RFW 선언문 (`main.rfwtxt` / `widget.rfwtxt`) + `logic.js` |
| **실행 컨테이너** | `second-layer` 임베디드 WebView (`_BodockNativeWebContainer`) | `BodockRfwView` (`Runtime` + `DynamicContent` + `RemoteWidget`) |
| **홈 화면 위젯 지원** | 전체 앱 실행 (`modal` 팝업 또는 `fullScreen`) | 홈 그리드 위젯 (`defaultSpanX` × `defaultSpanY`) + 앱 동시 지원 |
| **SDK / API 접근** | `window.BodockSDK` (UMD/전역 `bodock-sdk.js` + `bodock-sdk.d.ts` IntelliSense) | `onEvent(name, args, state, sys)` 및 `BodockSyscalls` 직접 바인딩 |
| **URL 단독 패키징** | 지원 (`manifest.json`의 `url` 필드만으로 웹 앱 등록 가능) | 미지원 (`.bodock` 번들 패키징 필수) |
| **스토어 배포 정책** | 안전 권한 사용 시 `store-pr-bot` 자동 머지 | 메인테이너(`@hiJiwho`) 검수 필수 |

> **권장 사항**: 대부분의 서드파티 모듈은 개발 속도가 빠르고 기존 웹 생태계(Tailwind, Chart.js, React 등)와 로컬 Mock 모드를 그대로 활용할 수 있는 **HTML5 WebView (`--type=web`, `secondmod`)** 방식을 권장합니다.

---

## 3. `manifest.json` 전체 스키마 명세

모든 Bo-dock 모듈은 루트 디렉터리에 `manifest.json` 파일을 포함해야 합니다. 커널의 `BodockModuleManifest`와 `bodock-cli.mjs validate`가 검증하는 전체 스키마는 다음과 같습니다.

| 필드 | 타입 | 필수 여부 | 기본값 | 설명 |
| --- | --- | --- | --- | --- |
| `id` | `string` | **필수** | - | kebab-case 고유 식별자 (`/^[a-z0-9][a-z0-9-_]{1,63}$/`). **저장소 폴더명과 정확히 일치**해야 함 (예: `ext-study-timer`). |
| `name` | `string` | **필수** | - | Bo-dock Store 및 런처에 표시되는 모듈 이름. |
| `version` | `string` | **필수** | `"0.9.0"` | 3~4자리 SemVer 형식 버전 (예: `"0.9.0"`, `"1.0.0"`, `"1.2.0-beta"`, `"0.9.0+2"`). 자동 업데이트 비교 기준. |
| `layer` | `string` | **필수** | `"secondmod"` | `"secondmod"` (서드파티 웹/HTML5), `"firstmod"` (RFW+JS), `"sysmod"` (시스템 전용). 외부 PR은 `"secondmod"`만 허용. |
| `permissions` | `string[]` | **필수** | `[]` | 모듈이 요청하는 권한 배열 (`"school"`, `"neis"`, `"kv"`, `"net"`, `"toast"`, `"openModule"` 등). 미사용 시 `[]`. |
| `developer` | `object \| string` | **필수** | - | 개발자 정보. 문자열 또는 `{ "name": "이름", "github": "@handle", "contact": "...", "url": "..." }`. |
| `presentation` | `string` | **필수** | `"modal"` | 실행 창 모드. `"modal"`(글래스모피즘 팝업 모달, 화면 폭 600px 미만에서는 전체 화면 자동 폴백) 또는 `"fullScreen"`. |
| `entry` | `string` | 조건부 필수 | - | 진입 파일 (`"index.html"` 또는 `"logic.js"`). `url`이 없는 경우 필수. |
| `url` | `string` | 조건부 필수 | `null` | URL 기반(NW.js 스타일) `secondmod`의 `https://` 주소. `entry` 대신 단독 사용 가능. |
| `roles` | `string[]` | **PR 필수** | `["class", "teacher", "student"]` | 지원 사용자 역할 배열. `Bodock-store` PR에서는 `"teacher"`, `"student"`, `"class"` 중 최소 1개 이상 명시 필수. |
| `category` | `string` | 선택 | `"tools"` | 스토어 카테고리 (`"classroom"`, `"tools"`, `"study"`, `"web"`, `"productivity"` 등). |
| `description` | `string` | 선택 | `""` | 스토어 카드 및 헤더 부제목 설명. |
| `ui` | `object` | RFW 필수 | `null` | RFW 레이아웃 스펙: `{ "widget": "widget.rfwtxt", "app": "main.rfwtxt", "defaultSpanX": 2, "defaultSpanY": 2 }`. |
| `icon` | `string` | 선택 | `"widgets"` | Material 아이콘 식별자 (예: `"schedule"`, `"restaurant"`, `"public"`). |
| `accentColor` | `string` | 선택 | `"#00F5D4"` | 모듈 강조 색상 (HEX 코드). |

---

## 4. HTML5 WebView (`second-layer`) 모듈 제작하기

`second-layer`는 Android(`webview_flutter`), macOS/iOS(`WKWebView`), Windows(`webview_windows` Edge WebView2)에서 네이티브 임베디드 WebView를 실행하는 Layer 1A 호스트입니다.

### 방식 A: 번들 HTML5 앱 (오프라인 지원 + `BodockSDK` 전체 활용)

#### 디렉터리 구조
```text
ext-class-dashboard/
├── manifest.json
├── bodock-sdk.js     # bodock-cli.mjs init 시 자동 복사 (오프라인 동작 보장)
├── index.html
└── app.js            # (선택)
```

#### `manifest.json`
```json
{
  "id": "ext-class-dashboard",
  "name": "우리 반 대시보드",
  "version": "0.9.0",
  "layer": "secondmod",
  "category": "classroom",
  "description": "오늘의 급식·시간표와 학급 메모를 한 화면에 보여주는 서드파티 대시보드",
  "entry": "index.html",
  "icon": "dashboard",
  "accentColor": "#00F5D4",
  "presentation": "modal",
  "roles": ["class", "teacher"],
  "permissions": ["school", "neis", "kv", "toast"],
  "developer": {
    "name": "홍길동",
    "github": "@gildong"
  }
}
```

#### `index.html`
```html
<!doctype html>
<html lang="ko">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>우리 반 대시보드 · Bo-dock Module</title>
  <script>window.__BODOCK_MODULE_ID__ = 'ext-class-dashboard';</script>
  <script src="./bodock-sdk.js"></script>
  <style>
    :root { color-scheme: dark; }
    body {
      margin: 0; padding: 20px;
      background: #090d16; color: #f8fafc;
      font-family: -apple-system, BlinkMacSystemFont, "Pretendard", sans-serif;
    }
    .card {
      background: #111827; border: 1px solid #1f2937;
      border-radius: 14px; padding: 16px; margin-bottom: 12px;
    }
    button {
      background: #00f5d4; color: #090d16; border: 0;
      border-radius: 8px; padding: 8px 14px; font-weight: 700; cursor: pointer;
    }
  </style>
</head>
<body>
  <h2 id="school-title">학교 정보 불러오는 중...</h2>
  <p id="env-badge"></p>

  <div class="card">
    <h3>오늘의 시간표</h3>
    <ul id="timetable-list"></ul>
  </div>

  <div class="card">
    <h3>오늘의 급식</h3>
    <p id="meal-text">불러오는 중...</p>
  </div>

  <div class="card">
    <h3>학급 메모</h3>
    <input id="memo-input" type="text" placeholder="메모를 입력하세요" />
    <button id="save-btn">저장</button>
  </div>

  <script>
    async function bootstrap() {
      const sdk = window.BodockSDK;
      document.getElementById('env-badge').textContent =
        sdk.isNative ? `Bo-dock Native (SDK v${sdk.version})` : `로컬 개발 목(Mock) 모드 (SDK v${sdk.version})`;

      // 1. 학교 프로필 조회
      const profile = await sdk.school.getProfile();
      document.getElementById('school-title').textContent =
        `${profile.schoolName} ${profile.grade}학년 ${profile.classNo}반`;

      // 2. 오늘 시간표 조회
      const tt = await sdk.timetable.getToday({
        grade: profile.grade,
        classNo: profile.classNo,
      });
      document.getElementById('timetable-list').innerHTML = (tt.periods || [])
        .map((p) => `<li>${p.period}교시 · ${p.subject} (${p.teacher || '-'})</li>`)
        .join('');

      // 3. 오늘 급식 조회
      const meal = await sdk.neis.getMeal({ offsetDays: 0 });
      document.getElementById('meal-text').textContent =
        `${(meal.dishes || []).join(', ')} (${meal.calories || ''})`;

      // 4. 격리된 KV 저장소 복원 및 저장
      const savedMemo = await sdk.kv.get('class_memo');
      if (savedMemo) document.getElementById('memo-input').value = savedMemo;

      document.getElementById('save-btn').addEventListener('click', async () => {
        const text = document.getElementById('memo-input').value.trim();
        await sdk.kv.set('class_memo', text);
        await sdk.ui.toast('학급 메모가 저장되었습니다.');
      });
    }

    window.addEventListener('DOMContentLoaded', bootstrap);
  </script>
</body>
</html>
```

> **TypeScript IntelliSense 지원**: 프로젝트에 `sdk/bodock-sdk/bodock-sdk.d.ts`를 복사하거나 `/// <reference path="./bodock-sdk.d.ts" />`를 추가하면 VS Code에서 `BodockSDK` 전체 타입 자동 완성을 받을 수 있습니다. 온라인 CDN(`https://bodock.web.app/sdk/bodock-sdk.js`)도 함께 배포됩니다.

### 방식 B: URL 기반(NW.js 스타일) 웹사이트 앱

HTML 파일 없이 `manifest.json` 하나만으로 기존 `https://` 웹 서비스를 Bo-dock 모듈로 등록할 수 있습니다. `BodockModuleLauncher`는 `isUrlOnly` 모듈을 감지하면 `second-layer` 임베디드 WebView에 `url`을 전달하여 실행합니다.

```json
{
  "id": "ext-web-whiteboard",
  "name": "수업 웹 보드",
  "version": "0.9.0",
  "layer": "secondmod",
  "category": "web",
  "description": "외부 HTTPS 웹 도구를 Bo-dock 인앱 컨테이너로 실행",
  "url": "https://example.com/board",
  "presentation": "fullScreen",
  "roles": ["class", "teacher"],
  "permissions": [],
  "developer": {
    "name": "홍길동",
    "github": "@gildong"
  }
}
```

---

## 5. 네이티브 RFW+JS (`firstmod`) 모듈 제작하기

네이티브 RFW+JS 모듈은 Flutter **RFW(Remote Flutter Widgets)** 엔진(`BodockRfwView`)을 통해 60fps 네이티브 UI로 렌더링되며, Bo-dock Class 홈 화면의 **초정밀 그리드(15×9 / 9×15)**에 배치되는 위젯(`widget.rfwtxt`)과 앱(`main.rfwtxt` / `app.rfwtxt`)을 제공합니다.

### 디렉터리 구조
```text
ext-focus-timer/
├── manifest.json
├── main.rfwtxt      # 메인 앱 RFW 선언문 (ui.app)
├── widget.rfwtxt    # (선택) 홈 화면 그리드 위젯 선언문 (ui.widget)
└── logic.js         # 초기 상태 및 이벤트 핸들러 (entry)
```

### `manifest.json`
```json
{
  "id": "ext-focus-timer",
  "name": "집중 타이머",
  "version": "0.9.0",
  "layer": "firstmod",
  "category": "tools",
  "description": "60fps 네이티브 RFW 수업 타이머",
  "entry": "logic.js",
  "ui": {
    "app": "main.rfwtxt",
    "widget": "widget.rfwtxt",
    "defaultSpanX": 3,
    "defaultSpanY": 2
  },
  "icon": "timer",
  "accentColor": "#3B82F6",
  "presentation": "modal",
  "roles": ["class", "teacher"],
  "permissions": ["kv", "toast"],
  "developer": {
    "name": "홍길동",
    "github": "@gildong"
  }
}
```

### `main.rfwtxt` (RFW 선언문)
`BodockRfwView`는 `core.widgets`, `core.material`, `bodock.core` 3개 라이브러리를 기본 등록하며, `data.*` 키로 `DynamicContent`를 바인딩하고 `event "<이름>" { ... }`로 이벤트를 디스패치합니다.

```dart
import core.widgets;
import core.material;

widget root = Container(
  color: 0xFF090D16,
  padding: [20.0],
  child: Column(
    crossAxisAlignment: "stretch",
    children: [
      Text(
        text: data.title,
        style: { fontSize: 18.0, fontWeight: "bold", color: 0xFFF8FAFC },
      ),
      SizedBox(height: 10.0),
      Text(
        text: data.timerStatus,
        style: { fontSize: 28.0, fontWeight: "bold", color: 0xFF00F5D4 },
      ),
      SizedBox(height: 16.0),
      Row(
        children: [
          ElevatedButton(
            onPressed: event "start_timer" { minutes: 5, seconds: 0 },
            child: Text(text: "5분 시작"),
          ),
          SizedBox(width: 10.0),
          OutlinedButton(
            onPressed: event "reset_timer" {},
            child: Text(text: "초기화"),
          ),
        ],
      ),
    ],
  ),
);
```

### `logic.js`
```javascript
export function getInitialState() {
  return {
    title: '집중 타이머',
    timerStatus: '타이머 대기 중',
  };
}

export async function onEvent(name, args, state, sys) {
  if (name === 'start_timer') {
    const minutes = args.minutes ?? 5;
    await sys.kvSet('last_minutes', minutes);
    return { ...state, timerStatus: `${minutes}분 집중 모드 실행 중` };
  }
  if (name === 'reset_timer') {
    return { ...state, timerStatus: '타이머 대기 중 (초기화됨)' };
  }
  return state;
}
```

---

## 6. `BodockSDK` 전체 API 레퍼런스

`bodock-sdk.js`는 UMD(CommonJS/AMD/전역) 형식으로 배포되며 `window.BodockSDK`를 노출합니다.

### 메타 속성
- `BodockSDK.version` (`readonly string`): 현재 SDK 버전 (`"2.0.0"`)
- `BodockSDK.isNative` (`readonly boolean`): Bo-dock 네이티브 런타임(`window.BodockBridge` 또는 `window.sys`) 내부 실행 여부. `false`이면 로컬 개발 Mock 모드로 동작.

### API 요약표 (라이브 SDK v2.0.0 기준)

| 네임스페이스.메서드 | 필요 권한 | 내부 매핑 (Kernel / IPC) | 설명 |
| --- | --- | --- | --- |
| `BodockSDK.school.getProfile()` | `school` | `sys.ipc('sys-school', 'getProfile')` | 활성 학교·학급·역할 프로필 조회 |
| `BodockSDK.neis.getMeal(options?)` | `neis` | `sys.ipc('sys-neis', 'getMeal')` | NEIS 일일 급식 식단·칼로리 조회 |
| `BodockSDK.neis.getMonthMeals(options?)` | `neis` | `sys.ipc('sys-neis', 'getMonthMeals')` | NEIS 월간 급식 식단 조회 |
| `BodockSDK.neis.getSchedule(options?)` | `neis` | `sys.ipc('sys-neis', 'getSchedule')` | NEIS 학사일정 조회 |
| `BodockSDK.timetable.getToday(options?)` | `timetable` | `sys.ipc('sys-neis', 'getTimetable')` | 컴시간(Primary) / NEIS(Fallback) 오늘 시간표 조회 |
| `BodockSDK.timetable.getWeek(options?)` | `timetable` | `sys.ipc('sys-neis', 'getTimetable')` | 주간(월~금) 시간표 조회 |
| `BodockSDK.kv.get(key)` / `set(key, value)` / `remove(key)` | `kv` | `sys.fs` (`kvGet/kvSet/kvRemove`) | 모듈 격리 KV 저장소 읽기·쓰기·삭제 |
| `BodockSDK.storage.get(key)` / `set(key, value)` / `remove(key)` / `clear()` | `storage` | 모듈 스코프 로컬 스토리지 | 안전 권한(`SAFE_PERMS`) 모듈 전용 로컬 저장소 |
| `BodockSDK.toast.show(message)` | `toast` | 커널 UI 브리지 (`SnackBar`) | 비차단 플로팅 토스트 알림 표시 |
| `BodockSDK.theme.get()` | `theme` | 커널 테마 팔레트 | 현재 Bo-dock 테마(`dark`/`light`, 색상 토큰) 조회 |
| `BodockSDK.widget.getSize()` / `onResize(cb)` / `openApp(params?)` / `requestRefresh()` | 없음 | 홈 위젯 런타임 (`id`, `isWidgetMode`) | 홈 위젯 크기(`micro`/`small`/`medium`(area≤4)/`large`) 및 앱 실행 |
| `BodockSDK.ui.toast(message)` / `ui.close()` | `toast` / 없음 | 호환 UI 헬퍼 | 하위 호환 토스트(`toast.show` 위임) 및 현재 뷰 닫기 |

---

### 6.1 `BodockSDK.school.getProfile()`

- **필요 권한**: `school`
- **시그니처**: `BodockSDK.school.getProfile(): Promise<SchoolProfile>`
- **반환 객체 (`SchoolProfile`)**:
  ```json
  {
    "schoolId": "bodock-demo-hs",
    "schoolName": "서울보독고등학교",
    "grade": 2,
    "classNo": 3,
    "role": "class",
    "schoolKind": "고등학교",
    "atptCode": "J10",
    "sdSchulCode": "7530000"
  }
  ```

---

### 6.2 `BodockSDK.timetable.getToday(options?)` / `getWeek(options?)`

컴시간(`comci.net` 직접 파싱 우선) 및 NEIS 시간표 API를 통해 학급 시간표를 조회하며, 오프라인 시 마지막 캐시를 반환합니다.

- **필요 권한**: `timetable`
- **시그니처**:
  - `BodockSDK.timetable.getToday(options?: TimetableOptions): Promise<TimetableDayResult>`
  - `BodockSDK.timetable.getWeek(options?: TimetableOptions): Promise<TimetableWeekResult>`
- **옵션 (`TimetableOptions`, 모두 선택)**:
  - `offset` (`number`): 주차 오프셋 (`0`=이번 주, `1`=다음 주)
  - `grade` (`number`): 학년 (미지정 시 학교 프로필 값)
  - `classNo` (`number`): 반 (미지정 시 학교 프로필 값)
  - `weekday` (`number`): 요일 (`1`=월 ~ `5`=금)
- **반환 객체 (`TimetableResult`)**:
  ```json
  {
    "grade": 2,
    "classNo": 3,
    "weekday": 1,
    "isWeekend": false,
    "offset": 0,
    "schoolName": "서울보독고등학교",
    "comciganCode": 12345,
    "periods": [
      { "period": 1, "subject": "문학", "teacher": "김지훈", "room": "2-3", "changed": false },
      { "period": 2, "subject": "수학Ⅰ", "teacher": "박서연", "room": "2-3", "changed": false }
    ],
    "days": [ [ /* 월~금 전체 2차원 배열 */ ] ],
    "origin": "comcigan",
    "updatedAt": 1796544807000
  }
  ```
  - `origin`: `"comcigan" | "neis" | "cache" | "fallback" | "mock"`

---

### 6.3 `BodockSDK.neis.getMeal(options?)`

NEIS `mealServiceDietInfo` API로 급식 식단 및 칼로리를 조회합니다.

- **필요 권한**: `neis`
- **시그니처**: `BodockSDK.neis.getMeal(options?: MealOptions): Promise<MealResult>`
- **옵션 (`MealOptions`, 모두 선택)**:
  - `offsetDays` (`number`): 오늘 기준 오프셋 (`0`=오늘, `1`=내일, `-1`=어제)
  - `ymd` (`string`): 명시적 날짜 (`YYYYMMDD`)
- **반환 객체 (`MealResult`)**:
  ```json
  {
    "ymd": "20261206",
    "requestedYmd": "20261206",
    "isExactDate": true,
    "dateLabel": "12월 6일 (일) 급식",
    "offsetDays": 0,
    "schoolName": "서울보독고등학교",
    "dishes": [
      "현미밥",
      "쇠고기미역국 (5.6.16)",
      "돈육김치볶음 (5.6.9.10)",
      "배추김치 (9)"
    ],
    "calories": "785.4 Kcal",
    "origin": "neis",
    "updatedAt": 1796544807000
  }
  ```

---

### 6.4 `BodockSDK.kv.get(key)` / `set(key, value)` / `remove(key)`

모듈 ID별 네임스페이스로 격리된 영구 Key-Value 저장소(`bodock_kv_<moduleId>_<key>`)를 조작합니다.

- **필요 권한**: `kv`
- **시그니처**:
  - `BodockSDK.kv.get<T = unknown>(key: string): Promise<T | null>`
  - `BodockSDK.kv.set<T = unknown>(key: string, value: T): Promise<void>`
  - `BodockSDK.kv.remove(key: string): Promise<void>`
- **예제**:
  ```javascript
  await BodockSDK.kv.set('prefs', { volume: 0.8, autoRefresh: true });
  const prefs = await BodockSDK.kv.get('prefs');
  await BodockSDK.kv.remove('old_key');
  ```

---

### 6.5 `BodockSDK.toast.show(message)` / `BodockSDK.ui.toast(message)` / `BodockSDK.ui.close()`

- **`BodockSDK.toast.show(message: string): Promise<void>`** (권한: `toast`, 권장): 네이티브 플로팅 스낵바 표시
- **`BodockSDK.ui.toast(message: string): Promise<void>`** (권한: `toast`): `toast.show`에 위임하는 하위 호환 헬퍼
- **`BodockSDK.ui.close(): Promise<void>`**: 현재 모달/뷰 닫기

```javascript
await BodockSDK.toast.show('학급 메모가 저장되었습니다.');
await BodockSDK.ui.close();
```

---

### 6.6 `BodockSDK.storage.*` / `BodockSDK.theme.get()` / `BodockSDK.widget.*`

라이브 SDK v2.0.0에서는 보안 경계 유지를 위해 raw `sys.ipc`를 외부 모듈에 직접 노출하지 않으며, 안전 권한(`SAFE_PERMS`) 기반 공개 API를 제공합니다.

- **`BodockSDK.storage`** (권한: `storage`): `get<T>(key)`, `set<T>(key, value)`, `remove(key)`, `clear()`
- **`BodockSDK.theme.get()`** (권한: `theme`): 현재 Bo-dock 테마 팔레트(`mode`, `accentColor`, `backgroundColor`, `cardColor`, `textColor` 등) 반환
- **`BodockSDK.widget`** (권한 없음): `id`, `isWidgetMode`, `getSize()`, `onResize(listener)`, `openApp(params?)`, `requestRefresh()`

---

## 7. 권한 모델 (Permission Model)

Bo-dock은 **명시적 선언 + 최소 권한 원칙(Least Privilege)**을 적용합니다. `manifest.json`의 `permissions` 배열에 선언하지 않은 권한이 필요한 API를 호출하면 커널 브리지에서 호출이 거부됩니다.

| 권한 키 | 허용되는 `BodockSDK` API | 보안 및 데이터 범위 | `Bodock-store` PR 심사 유형 |
| --- | --- | --- | --- |
| `storage` | `storage.get`, `storage.set`, `storage.remove`, `storage.clear` | 해당 모듈 전용 로컬 스토리지 (`bodock_sdk_storage_<id>_*`) | **자동 머지 대상** (`SAFE_PERMS`) |
| `theme` | `theme.get` | 현재 Bo-dock 테마 팔레트 읽기 (데이터 접근 없음) | **자동 머지 대상** (`SAFE_PERMS`) |
| `toast` | `toast.show`, `ui.toast` | 화면 하단 알림 표시 전용 (데이터 접근 없음) | **자동 머지 대상** (`SAFE_PERMS`) |
| `kv` | `kv.get`, `kv.set`, `kv.remove` | 해당 모듈 ID로 격리된 커널 KV 저장소 접근 (`bodock_kv_<id>_*`) | **메인테이너 수동 검수** (`needs-maintainer-review`) |
| `school` | `school.getProfile` | 학교명, 학교 ID, 학년·반, 교육청·학교 코드 읽기 | **메인테이너 수동 검수** (`needs-maintainer-review`) |
| `neis` | `neis.getMeal`, `neis.getMonthMeals`, `neis.getSchedule` | NEIS 급식·학사일정 조회 | **메인테이너 수동 검수** (`needs-maintainer-review`) |
| `timetable` | `timetable.getToday`, `timetable.getWeek` | 컴시간/NEIS 학급 시간표 조회 | **메인테이너 수동 검수** (`needs-maintainer-review`) |
| `net` / `fs` / `auth` / `cloud-core` / `os.*` | **외부(`second`/`third`) 모듈 차단** | `BodockPermissionGuard`에서 외부 모듈 호출 엄격 차단 (퍼스트파티/시스템 전용) | **외부 PR 불가** |

> **PR 봇 심사 참고**: `Bodock-store/.github/workflows/store-pr-bot.yml`은 현재 `storage`, `theme`, `toast`를 자동 머지 안전 권한(`SAFE_PERMS`)으로 분류합니다. `school`, `neis`, `timetable`, `kv` 권한이 선언되면 JSON 스키마 검증 통과 후 `needs-maintainer-review` 라벨이 자동 부착되며 `@hiJiwho` 검토 후 머지됩니다. `net`, `fs`, `auth`, `cloud-core`, `class-messaging`, `zip`, `os.*`는 `BodockPermissionGuard`에 의해 외부 모듈에서 차단됩니다.

---

## 8. `bodock-cli.mjs` 개발 도구 사용법

`sdk/bodock-sdk/bodock-cli.mjs`는 외부 npm 의존성이 전혀 없는(Zero-Dependency) **Node.js 18+ 전용 CLI**입니다. Pure JS ZIP(Store-0) 라이터를 내장하고 있어 Python이나 별도 압축 도구 없이 모든 OS에서 `.bodock` 번들을 빌드합니다.

### 명령어 요약

```bash
node sdk/bodock-sdk/bodock-cli.mjs init <module-id> [--type=web|rfw] [--name="모듈 이름"]
node sdk/bodock-sdk/bodock-cli.mjs validate <module-dir>
node sdk/bodock-sdk/bodock-cli.mjs pack <module-dir> [--out=<output.bodock>]
```

---

### 8.1 `init` — 새 모듈 스캐폴딩

```bash
# HTML5 WebView (secondmod) 모듈 생성 — bodock-sdk.js 자동 번들링
node sdk/bodock-sdk/bodock-cli.mjs init ext-demo --type=web --name="교실 메모장"

# 네이티브 RFW+JS (firstmod) 모듈 생성
node sdk/bodock-sdk/bodock-cli.mjs init ext-popup --type=rfw --name="빠른 알림판"
```

- `<module-id>`는 2~64자 소문자·숫자·하이픈(`-`)·언더스코어(`_`)만 허용합니다 (`/^[a-z0-9][a-z0-9-_]{1,63}$/`).
- `--type=web`: `templates/web-module/`을 복사하고 `manifest.json`, `index.html`, 오프라인용 `bodock-sdk.js`를 자동 구성합니다.
- `--type=rfw`: `templates/rfw-module/`을 복사하고 `manifest.json`, `main.rfwtxt`, `logic.js`를 구성합니다.

### 8.2 `validate` — 정적 스키마 및 문법 검증

```bash
node sdk/bodock-sdk/bodock-cli.mjs validate ./ext-demo
```

**자동 검증 항목**:
1. `manifest.json` 존재 여부 및 JSON 파싱 유효성
2. 필수 필드 검사: `id`(kebab-case), `name`, `version`(3~4자리 SemVer, 예: `0.9.0`), `layer`(`secondmod` / `firstmod` / `sysmod`), `permissions`(문자열 배열), `developer`(문자열 또는 `name` 포함 객체), `presentation`(`modal` 또는 `fullScreen`)
3. `entry` 또는 `url` 중 하나 이상 명시 여부 및 지정된 `entry`, `ui.app`, `ui.widget` 파일 실존 여부
4. `logic.js`가 존재하는 경우 `node --check logic.js`를 통한 JavaScript 문법 검사
5. 디렉터리명과 `manifest.id` 불일치 시 경고 출력 (`Bodock-store` PR 필수 규칙 안내)

### 8.3 `pack` — `.bodock` 번들 패키징

```bash
node sdk/bodock-sdk/bodock-cli.mjs pack ./ext-demo
# 또는 출력 경로 지정:
node sdk/bodock-sdk/bodock-cli.mjs pack ./ext-demo --out=./dist/ext-demo-0.9.0.bodock
```

- 패키징 직전 자동으로 `validate`를 실행하며, 오류가 있으면 번들을 생성하지 않습니다.
- `.DS_Store`, `Thumbs.db`, `.git`, 기존 `.bodock` 파일은 자동 제외됩니다.
- 출력 시 파일 크기(바이트)와 **SHA-256 해시**를 콘솔에 출력하여 스토어 등록·사이드로딩 검증에 바로 활용할 수 있습니다.

> **로컬 개발 서버**: `node tools/bodock_cli/bin/bodock.js dev ./ext-demo --port=8787`을 사용하면 CORS 헤더가 포함된 로컬 HTTP 서버로 즉시 브라우저 테스트를 수행할 수 있습니다.

---

## 9. 로컬 개발 목(Mock) 모드

`bodock-sdk.js`는 실행 시 `window.BodockBridge` 또는 `window.sys`가 감지되지 않으면(`BodockSDK.isNative === false`) 자동으로 **로컬 개발 목(Mock) 모드**로 동작합니다. 따라서 일반 웹 브라우저(Chrome, Edge, Safari)에서 `index.html`을 여는 것만으로 모든 SDK API를 즉시 테스트할 수 있습니다.

### Mock 모드 기본 동작

| API | 네이티브 WebView (`isNative: true`) | 로컬 브라우저 Mock 모드 (`isNative: false`) |
| --- | --- | --- |
| `school.getProfile()` | `sys-school` IPC 실제 프로필 | `{ schoolId: 'bodock-demo-hs', schoolName: '보독고등학교 (로컬 개발 모드)', grade: 2, classNo: 3, role: 'class', schoolKind: 'high', atptCode: 'J10', sdSchulCode: '7530000' }` |
| `timetable.getToday()` / `timetable.getWeek()` | 컴시간/NEIS 실시간 시간표 | 5일(월~금) × 6교시 샘플 시간표 (`origin: 'mock'`) |
| `neis.getMeal()` | NEIS 오늘/내일 급식 식단 | 샘플 급식 메뉴 및 칼로리 (`origin: 'mock'`) |
| `kv.get` / `set` / `remove` | 커널 `SharedPreferences` | 브라우저 `localStorage` (`bodock_sdk_kv_<namespace>_<key>`, 실패 시 인메모리 폴백) |
| `ui.toast()` | Flutter 네이티브 `SnackBar` | 화면 하단 임시 DOM 토스트 + 콘솔 로그 |
| `ui.openModule()` / `ui.close()` | 실제 Bo-dock 모듈/모달 제어 | 콘솔 로그 출력 |
| `ipc.call()` | Layer 1A IPC 서비스 실행 | Mock 라우터 또는 `{ ok: true, mocked: true }` 반환 |

### 네임스페이스 지정
로컬 브라우저에서 모듈 ID 네임스페이스를 명시하려면 HTML에 `window.__BODOCK_MODULE_ID__ = 'ext-demo';`를 선언하거나 URL 쿼리 `?moduleId=ext-demo`를 붙여 실행합니다.

---

## 10. Bo-dock Store 사이드로딩(Sideloading) 테스트

공식 `Bodock-store` PR을 올리기 전에 실제 Bo-dock Class 또는 Bo-dock Tools 앱에서 모듈을 설치해 검증할 수 있습니다. `BodockStoreView`는 **웹 URL / 매니페스트 URL**과 **로컬 `.bodock` / `.zip` 파일** 사이드로딩을 모두 지원합니다.

### 사이드로딩 절차
1. `node sdk/bodock-sdk/bodock-cli.mjs validate ./ext-demo`로 검증 통과 확인
2. `node sdk/bodock-sdk/bodock-cli.mjs pack ./ext-demo`로 `.bodock` 번들 생성
3. Bo-dock 앱 → **Bo-dock Store** → 사이드로딩 버튼 클릭
4. 다음 두 모드 중 하나를 선택해 설치:
   - **로컬 `.bodock` 파일**: 생성된 `.bodock` 또는 `.zip` 파일 경로 입력 (`BodockModuleManager`가 로컬 아카이브의 `manifest.json`을 파싱하고 Zip-Slip 검증 + 원자적 스테이징 후 설치)
   - **URL 사이드로딩**: `manifest.json` URL, `.bodock` 패키지 URL, 또는 로컬 개발 서버(`http://127.0.0.1:8787/manifest.json`) / 웹 앱 URL 입력
5. 설치된 카드에서 **열기**를 눌러 실제 WebView(`BodockSDK.isNative === true`)와 권한 동작을 검증

### 실기기 테스트 체크포인트
- Windows(Edge WebView2), Android(WebView), macOS(WKWebView)에서 `BodockSDK.isNative === true` 확인
- `presentation: "modal"`(최대 860×700 글래스모피즘 팝업) 및 600px 미만 좁은 화면(자동 전체 화면 전환) 레이아웃 확인
- 네트워크 단절 시 `timetable.getToday` / `neis.getMeal` 오프라인 캐시 응답이 정상 렌더링되는지 확인

---

## 11. `Bodock-store` PR 제출 체크리스트

서드파티 모듈은 공식 스토어 저장소(`https://github.com/hiJiwho/Bodock-store`)에 Pull Request를 제출하여 배포합니다. PR이 생성되면 GitHub Actions의 **`store-pr-bot`**(`store-pr-bot.yml`)이 자동 심사를 수행합니다.

### 배포 흐름
1. `hiJiwho/Bodock-store` Fork → `modules/<모듈-id>/` 폴더에 `manifest.json` 및 파일(또는 `.bodock` 번들) 추가
2. `main` 브랜치로 Pull Request 생성
3. `store-pr-bot` 자동 검증:
   - **안전 권한 전용**: 자동 승인 및 `squash` 머지 → `scripts/build_registry.js` 실행 → `https://hijiwho.github.io/Bodock-store/registry.json` 자동 반영
   - **시스템/확장 권한 포함**: `needs-maintainer-review` 라벨 부착 → `@hiJiwho` 수동 검수 후 머지

### PR 제출 전 필수 체크리스트

- [ ] **경로 제한 준수**: PR에서 변경한 모든 파일이 `modules/<모듈-id>/` 하위 경로에만 위치하는가? (`docs/`, `scripts/` 등 외부 경로 수정 금지)
- [ ] **ID·폴더명 일치**: `modules/<모듈-id>/manifest.json`의 `id`와 폴더명 `<모듈-id>`가 정확히 일치하는가?
- [ ] **필수 필드 완성**: `id`, `name`, `version`(SemVer), `layer`, `permissions`, `developer`, `presentation`이 모두 유효한가?
- [ ] **외부 PR 제약 준수**: `"layer": "secondmod"`로 지정되었으며, `"required": true`를 포함하지 않았는가?
- [ ] **역할(`roles`) 필수 선택**: `"roles"` 배열에 `"teacher"`, `"student"`, `"class"` 중 최소 1개 이상 명시했는가? (미선택 시 봇 자동 반려)
- [ ] **진입점 존재**: `"url": "https://..."`(HTTPS 필수) 또는 `modules/<모듈-id>/<entry>`(`index.html` 등) 파일이 존재하는가?
- [ ] **CLI 사전 검증 통과**: `node sdk/bodock-sdk/bodock-cli.mjs validate modules/<모듈-id>` 결과가 `[PASS]`인가?
- [ ] **권한 최소화**: 실제로 호출하는 API 권한만 `permissions`에 선언했는가?
- [ ] **보안 점검**: API 키, 개인 토큰, 학생/교사 개인정보가 코드에 하드코딩되어 있지 않은가?
- [ ] **업데이트 PR 버전 증가**: 기존 모듈 수정 PR이라면 `version`을 이전 버전보다 높은 SemVer 값으로 올렸는가?

---

## 12. 트러블슈팅 및 모범 사례

| 증상 / 오류 | 원인 | 해결 방법 |
| --- | --- | --- |
| `BodockSDK.isNative`가 `false`로 나옴 | 일반 브라우저에서 열었거나 네이티브 WebView 브리지 미주입 | 로컬 개발 시 정상(Mock 모드). 실기기에서는 Bo-dock Store 사이드로딩으로 실행 확인 |
| `bodock-cli.mjs validate` 실패 (`developer` / `presentation`) | 필수 메타데이터 누락 | `manifest.json`에 `"developer": { "name": "..." }`와 `"presentation": "modal"`(또는 `"fullScreen"`) 추가 |
| `store-pr-bot` 자동 반려 | `roles` 누락, 폴더명≠`id`, `http://` URL, 또는 `modules/` 외부 파일 수정 | PR 봇 코멘트의 실패 항목 수정 후 다시 푸시 |
| `Zip-slip path traversal detected` 오류 | 수동 ZIP 압축 시 `../` 또는 절대 경로 포함 | 반드시 `node sdk/bodock-sdk/bodock-cli.mjs pack`으로 `.bodock` 생성 |
| 업데이트 후 구버전이 계속 표시됨 | `manifest.json`의 `version` 미증가 | SemVer 규칙에 따라 `version`을 올려야 자동 업데이트가 감지됨 |

### 개발 모범 사례
1. **오프라인 우선(Offline-First)**: `BodockSDK.kv.set`으로 마지막 데이터를 캐시하고, `origin === 'cache' || origin === 'fallback'`일 때도 UI가 자연스럽게 동작하도록 설계하세요.
2. **번들 경량화**: 부팅 시 5초 바운디드 자동 업데이트 안에 빠르게 동기화될 수 있도록 정적 리소스를 최소화하세요.
3. **전자칠판 터치 UX**: 교실 전자칠판(Bo-dock Class) 환경을 고려해 버튼 터치 영역을 `44×44px` 이상으로 유지하고 다크 테마(`#090D16` / `#111827`) 대비 고대비 색상을 사용하세요.
