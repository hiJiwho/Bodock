# Bodock Third-Party Module SDK (`bodock-sdk` v2.0.0)

> **이 저장소가 공식 배포처입니다**: <https://github.com/hiJiwho/bodock-sdk> (MIT · v2.0.0)
> **원본 소스 위치**: `hiJiwho/Bodock` 저장소의 `sdk/bodock-sdk` (동일 파일, 미러)

## GitHub에서 바로 받아 쓰기 (고정 URL)

| 대상 | URL |
| --- | --- |
| 저장소 | `https://github.com/hiJiwho/bodock-sdk` |
| SDK 번들 (원샷 스크립트) | `https://raw.githubusercontent.com/hiJiwho/bodock-sdk/main/bodock-sdk.js` |
| SDK ES 모듈 | `https://raw.githubusercontent.com/hiJiwho/bodock-sdk/main/bodock-sdk.mjs` |
| TypeScript 타입 | `https://raw.githubusercontent.com/hiJiwho/bodock-sdk/main/bodock-sdk.d.ts` |
| CLI 스크립트 | `https://raw.githubusercontent.com/hiJiwho/bodock-sdk/main/bodock-cli.mjs` |
| 브랜치 ZIP (압축) | `https://github.com/hiJiwho/bodock-sdk/archive/refs/heads/main.zip` |
| 릴리스 ZIP (`latest` 태그) | `https://github.com/hiJiwho/bodock-sdk/releases/latest/download/bodock-sdk.zip` |
| 버전 태그 ZIP | `https://github.com/hiJiwho/bodock-sdk/releases/download/v2.0.0/bodock-sdk.zip` |

### HTML 모듈에서 사용 예시

```html
<!-- Bodock 앱(sys-webview) 안에서 실행되는 모듈의 <head>에 그대로 넣어 사용 -->
<script src="https://raw.githubusercontent.com/hiJiwho/bodock-sdk/main/bodock-sdk.js"></script>
<script>
  const meal = await BodockSDK.neis.getMeal({ offsetDays: 0 });
  await BodockSDK.storage.set('last_topic', '체육 종목 투표');
</script>
```

### 매니페스트/코드에서 SDK URL을 참조하는 형식 (예시)

```json
{
  "id": "my-class-module",
  "sdk": "https://raw.githubusercontent.com/hiJiwho/bodock-sdk/main/bodock-sdk.js",
  "sdkVersion": "2.0.0"
}
```

- `raw.githubusercontent.com` URL은 저장소가 public이므로 별도 토큰 없이 바로 받을 수 있습니다.
- ZIP으로 받고 싶으면 릴리스 URL(`.../releases/latest/download/bodock-sdk.zip`)이나 저장소 `main.zip`을 쓰세요.
- npm을 쓰는 경우: `npm i bodock-sdk` / `npx bodock-sdk ...`.

---


누구나 HTML5 웹 앱 또는 HTTPS URL 기반으로 Bodock **Tier 3 서드파티 모듈 (`.web.BDM`)** 을 제작·로컬 개발·검증·패키징할 수 있는 공식 NPM 패키지 및 제로 의존성 SDK입니다.

- **NPM 패키지**: `bodock-sdk` (`npx bodock-sdk ...`, `npm i bodock-sdk`)
- **TypeScript 타입 정의**: `bodock-sdk.d.ts` (내장)
- **Bodock Store PR 제출**: `https://github.com/hiJiwho/Bodock-store`

---

## NPM 빠른 시작 (Quickstart)

> 요구 사항: **Node.js 18 이상**

### 1. 새 모듈 스캐폴딩 (`init`)
```bash
# HTML5 웹 모듈 생성 (접두사 없는 고유 ID 사용)
npx bodock-sdk init classroom-poll --type=html --name="실시간 학급 투표"

# 외부 HTTPS URL 모듈 생성
npx bodock-sdk init school-wiki --type=url --url="https://example.com" --name="학교 위키"
```

### 2. 로컬 핫 리로드 개발 서버 (`dev`)
```bash
npx bodock-sdk dev ./classroom-poll --port=4173
```
브라우저에서 `http://127.0.0.1:4173/` 를 열면 **Local Dev Mock Mode**가 자동 활성화되어, Bodock 앱 없이도 학교 프로필·급식·학사일정·시간표·KV·테마·토스트를 즉시 테스트할 수 있습니다. 파일을 저장하면 브라우저가 자동으로 새로고침됩니다.

### 3. 매니페스트 및 권한 검증 (`validate`)
```bash
npx bodock-sdk validate ./classroom-poll
```
`tier: "third"`, 접두사 없는 ID, 필수 스키마, 금지된 특권 권한(`auth`, `cloud-core`, `class-messaging`, `os.*`, `sys.*`) 여부를 검사하고 자동 머지 가능 여부를 안내합니다.

### 4. `.web.BDM` 패키징 (`pack`)
```bash
npx bodock-sdk pack ./classroom-poll
```
`classroom-poll.web.BDM` 번들과 `SHA-256` 해시, Schema v3 `registry.json` 스니펫이 출력됩니다.

---

## JavaScript / TypeScript API (`BodockSDK`)

`npm i bodock-sdk` 또는 `<script src="./bodock-sdk.js"></script>` 로 사용할 수 있습니다.

```js
import BodockSDK from 'bodock-sdk';

const profile = await BodockSDK.school.getProfile();
const meal = await BodockSDK.neis.getMeal({ offsetDays: 0 }); // 또는 { ymd: '20260515' }
const monthMeals = await BodockSDK.neis.getMonthMeals({ year: 2026, month: 5 });
const schedule = await BodockSDK.neis.getSchedule({ year: 2026, month: 5 });
const today = await BodockSDK.timetable.getToday();
const week = await BodockSDK.timetable.getWeek({ offset: 0 });

await BodockSDK.kv.set('last_topic', '체육 종목 투표');
const saved = await BodockSDK.kv.get('last_topic');
await BodockSDK.kv.remove('last_topic');

const theme = await BodockSDK.theme.get();
await BodockSDK.storage.set('draft', { text: '안녕하세요' });
await BodockSDK.toast.show('저장되었습니다!');

// 홈 화면 위젯 API (manifest.json의 widget.enabled: true 시)
if (BodockSDK.widget.isWidgetMode) {
  const size = BodockSDK.widget.getSize(); // { spanX, spanY, sizeClass }
  BodockSDK.widget.onResize((nextSize) => console.log(nextSize));
  await BodockSDK.widget.openApp({ from: 'widget' });
  await BodockSDK.widget.requestRefresh();
}
```

### 공개 API 및 권한 매트릭스 (4-Tier 정책)

| API | 필요 권한 | Bodock-store PR 심사 |
| --- | --- | --- |
| `BodockSDK.storage.*` | `storage` (또는 없음) | **자동 머지** |
| `BodockSDK.theme.get()` | `theme` | **자동 머지** |
| `BodockSDK.toast.show(msg)` | `toast` | **자동 머지** |
| `BodockSDK.school.getProfile()` | `school` | `needs-maintainer-review` |
| `BodockSDK.neis.getMeal()` / `getMonthMeals()` / `getSchedule()` | `neis` | `needs-maintainer-review` |
| `BodockSDK.timetable.getToday()` / `getWeek()` | `timetable` | `needs-maintainer-review` |
| `BodockSDK.kv.get()` / `set()` / `remove()` | `kv` | `needs-maintainer-review` |
| `auth`, `cloud-core`, `class-messaging`, `os.*`, `sys.*` | **금지 (특권 API)** | **자동 반려 (REJECT)** |


---

## 라이선스

MIT License — `LICENSE` 파일 참고. Copyright © 2026 Bodock Project.
