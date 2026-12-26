# Bodock SDK 공개 URL · 사용 예시 (슬롯 2의 코독 SDK URL 참조 기능용) — 2026-12-27

> 작성: 슬롯1. `hiJiwho/bodock-sdk` 공개 리포(생성 대기 — 아래 상태 참고)의 SDK URL 형식과 사용 예시.
> **현재 상태**: 리포 생성은 GitHub App 권한(Administration) 부족으로 **미생성**. 파일은 `evidence/bodock-sdk_repo_2026-12-27.bundle`(git bundle) / `evidence/bodock-sdk_v2.0.0_2026-12-27.zip`(zip, 35,542 B)에 준비 완료.

## 1. 저장소 (생성 후)

- `https://github.com/hiJiwho/bodock-sdk` (public · MIT · v2.0.0)
- 기본 브랜치 `main` · 내용: `bodock-sdk.js` · `bodock-sdk.mjs` · `bodock-sdk.d.ts` · `bodock-cli.mjs` · `templates/` · `README.md` · `LICENSE` · `package.json`
- **SDK v2.0.0 파일 원본**: `hiJiwho/Bodock`의 `sdk/bodock-sdk/` (동일 파일, 현재도 raw 접근 가능)

## 2. 안정 URL (리포 생성 후 즉시 동작하는 형식)

| 용도 | URL |
| --- | --- |
| SDK 번들(원샷 스크립트) | `https://raw.githubusercontent.com/hiJiwho/bodock-sdk/main/bodock-sdk.js` |
| SDK ES 모듈 | `https://raw.githubusercontent.com/hiJiwho/bodock-sdk/main/bodock-sdk.mjs` |
| TypeScript 타입 | `https://raw.githubusercontent.com/hiJiwho/bodock-sdk/main/bodock-sdk.d.ts` |
| CLI | `https://raw.githubusercontent.com/hiJiwho/bodock-sdk/main/bodock-cli.mjs` |
| 브랜치 ZIP | `https://github.com/hiJiwho/bodock-sdk/archive/refs/heads/main.zip` |
| 릴리스 ZIP(latest 태그) | `https://github.com/hiJiwho/bodock-sdk/releases/latest/download/bodock-sdk.zip` |
| 버전 태그 ZIP | `https://github.com/hiJiwho/bodock-sdk/releases/download/v2.0.0/bodock-sdk.zip` |
| 저장소 | `https://github.com/hiJiwho/bodock-sdk` |

### 지금 당장(리포 생성 전에도) 쓸 수 있는 대체 URL
- `https://raw.githubusercontent.com/hiJiwho/Bodock/main/sdk/bodock-sdk/bodock-sdk.js`
- `https://raw.githubusercontent.com/hiJiwho/Bodock/main/sdk/bodock-sdk/bodock-sdk.mjs`
- `https://raw.githubusercontent.com/hiJiwho/Bodock/main/sdk/bodock-sdk/bodock-sdk.d.ts`
- `https://raw.githubusercontent.com/hiJiwho/Bodock/main/sdk/bodock-sdk/bodock-cli.mjs`
(단, Bodock 리포 구조가 바뀌면 경로가 깨질 수 있어 새 리포 URL을 표준으로 권장)

## 3. URL 형식 규칙 (코독의 SDK URL 참조 기능 D에서 받아들이면 좋은 형태)

- 허용 스킴: `https`만 (`http`는 거부).
- 허용 호스트(권장 허용목록): `raw.githubusercontent.com`, `github.com`, `objects.githubusercontent.com` (release 자산 리다이렉트), `registry.npmjs.org`, `bodock.753210.xyz`.
- 패턴 예: `https://raw.githubusercontent.com/hiJiwho/bodock-sdk/main/bodock-sdk.js`
- 파일 확장자: `.js` / `.mjs` (스크립트), `.d.ts` (타입 참고용), `.zip` (릴리스 자산).
- 버전 고정 예: `https://raw.githubusercontent.com/hiJiwho/bodock-sdk/v2.0.0/bodock-sdk.js` (태그 존재 시) 또는 `…/releases/download/v2.0.0/bodock-sdk.zip`.

## 4. 매니페스트/코드 사용 예시 (참조용)

```json
{
  "id": "my-class-module",
  "version": "1.0.0",
  "tier": "third",
  "sdk": "https://raw.githubusercontent.com/hiJiwho/bodock-sdk/main/bodock-sdk.js",
  "sdkVersion": "2.0.0"
}
```

```html
<script src="https://raw.githubusercontent.com/hiJiwho/bodock-sdk/main/bodock-sdk.js"></script>
<script>
  const meal = await BodockSDK.neis.getMeal({ offsetDays: 0 });
  await BodockSDK.storage.set('last_topic', '체육 종목 투표');
</script>
```

```js
import BodockSDK from 'https://raw.githubusercontent.com/hiJiwho/bodock-sdk/main/bodock-sdk.mjs';
```
