# Bo-dock Third-Party Module SDK (`v0.7.0.0`)

누구나 HTML/JS 또는 네이티브 RFW+JS로 Bo-dock 서드파티 모듈을 제작·검증·패키징할 수 있는 공식 제로 의존성(Zero-dependency) SDK입니다.

- **CDN 스크립트**: `https://bodock.web.app/sdk/bodock-sdk.js`
- **TypeScript 타입 정의**: `https://bodock.web.app/sdk/bodock-sdk.d.ts`
- **전체 SDK 압축팩**: `https://bodock.web.app/sdk/bodock-sdk-v0.7.0.0.zip`

---

## 3단계 빠른 시작 (Quickstart)

> 요구 사항: **Node.js 18 이상** (별도 `npm install` 불필요)

### 1단계: 새 모듈 스캐폴딩 (`init`)
```bash
# 웹 모듈(HTML + bodock-sdk.js) 생성
node bodock-cli.mjs init ext-my-module --type=web --name="교실 메모장"

# 네이티브 RFW+JS 팝업 모듈 생성
node bodock-cli.mjs init ext-my-popup --type=rfw --name="빠른 알림판"
```
웹 모듈의 `index.html`을 Chrome/Edge에서 바로 열면 **Local Dev Mock Mode**가 자동 활성화되어, Bo-dock 앱 없이도 학교 프로필·급식·시간표·KV 스토리지를 즉시 테스트할 수 있습니다.

### 2단계: 매니페스트 및 문법 검증 (`validate`)
```bash
node bodock-cli.mjs validate ./ext-my-module
```
`manifest.json` 필수 스키마(`id`, `name`, `version`, `layer`, `permissions`, `developer`, `presentation`), 엔트리 파일 존재 여부, `logic.js` 문법 오류를 자동으로 검사합니다.

### 3단계: `.bodock` 패키징 (`pack`) 및 배포
```bash
node bodock-cli.mjs pack ./ext-my-module
```
현재 폴더에 `ext-my-module-0.7.0.0.bodock` 파일이 생성되며, 터미널에 `sha256`, `size`, 그리고 `Bodock-store/docs/registry.json`에 바로 붙여넣을 수 있는 JSON 스니펫이 출력됩니다.

- **로컬 테스트 (사이드로드)**: Bo-dock Store → **모듈 파일 불러오기(Sideload)**에서 `.bodock` 파일을 선택해 즉시 실행합니다.
- **스토어 공식 등록 (`Bodock-store` PR)**: `Bodock-store` 저장소에 모듈 폴더와 `docs/registry.json` 스니펫을 PR로 제출하면 자동 검증 후 스토어에 반영됩니다.

---

## 주요 JavaScript API (`BodockSDK`)

| API | 설명 |
| --- | --- |
| `BodockSDK.version` / `BodockSDK.isNative` | SDK 버전(`"0.7.0.0"`) 및 네이티브 런타임 여부 확인 |
| `await BodockSDK.school.getProfile()` | `{ schoolId, schoolName, grade, classNo, role }` 조회 |
| `await BodockSDK.neis.getTimetable({ offset })` | 학급 시간표 조회 (`offset`: 주차 오프셋) |
| `await BodockSDK.neis.getMeal({ offsetDays })` | 급식 식단 조회 (`offsetDays`: `0` 오늘, `1` 내일) |
| `await BodockSDK.kv.get(key)` / `.set(key, val)` | 모듈 샌드박스 KV 저장 (로컬 개발 시 `localStorage` 자동 폴백) |
| `await BodockSDK.ui.toast(msg)` | 하단 토스트 알림 표시 |
| `await BodockSDK.ui.openModule(id, params)` | 다른 Bo-dock 모듈 실행 |
| `await BodockSDK.ui.close()` | 현재 모듈 창 닫기 요청 |
| `await BodockSDK.ipc.call(service, method, params)` | Layer 1A 시스템 IPC 서비스 직접 호출 |

VS Code에서 자동 완성을 쓰려면 JS 파일 상단에 아래 주석을 추가하세요:
```js
/// <reference path="./bodock-sdk.d.ts" />
```
