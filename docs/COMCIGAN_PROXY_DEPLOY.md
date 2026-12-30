# 컴시간 프록시(`/api/comcigan/*`) 복구 및 배포 가이드

## 1. 증상 및 원인 진단
실기 E2E(2026-12-28)에서 `https://bodock.753210.xyz/api/comcigan/*`(`health`, `search`, `by-school`, `by-neis`) 전 엔드포인트가 **HTTP 404 Google "Page not found" HTML**을 반환하는 현상이 확인되었습니다.

### 저장소 설정 현황
- 핸들러: `functions/src/comcigan.js` (`/api/comcigan/health|search|timetable|lookup|by-teacher|by-school|by-neis`)
- Cloud Functions 엔트리포인트: `functions/index.js` (`export const comcigan`, region `asia-northeast3`)
- Firebase Hosting Rewrite: `firebase.json` 내 호스팅 타겟(`bodock`, `bodock-teacher`, `bdm`, `bodock-by-jiwho`)에 `/api/comcigan/** -> function comcigan (asia-northeast3)` rewrite가 이미 정의되어 있음

### 주요 발생 원인
1. **Cloud Function `comcigan` 미배포 또는 배포 보류(pending/failed)**: Hosting rewrite가 참조하는 `comcigan` 함수가 `asia-northeast3` 리전에 배포되지 않았거나 권한/빌드 오류로 삭제·비활성화된 상태.
2. **Hosting Rewrite 미배포**: `firebase.json`에는 rewrite가 반영되었으나 해당 호스팅 타겟(`bodock` 등)으로 `firebase deploy --only hosting:<target>`가 수행되지 않은 상태.
3. **도메인-타겟 매핑 불일치**: `bodock.753210.xyz` 커스텀 도메인이 연결된 Hosting 사이트에 `/api/comcigan/**` rewrite가 누락된 상태.

---

## 2. 배포 전 로컬 검증
```bash
cd functions
npm install
node --test test/comcigan.test.mjs test/comcigan_cache_rl.test.mjs test/comcigan_proxy_404_fallback.test.mjs
```

---

## 3. Firebase 배포 절차
Firebase CLI 로그인 및 프로젝트 확인 후 함수와 호스팅 rewrite를 함께 배포합니다.

```bash
# 1) 프로젝트 및 함수 상태 확인
firebase projects:list
firebase functions:list --project <project>

# 2) comcigan 함수 + 해당 호스팅 타겟 동시 배포
firebase deploy --project <project> --only functions:comcigan,hosting:bodock

# (필요 시 다른 타겟도 동기화)
firebase deploy --project <project> --only hosting:bodock-teacher,hosting:bdm,hosting:bodock-by-jiwho
```

---

## 4. 배포 후 검증

### 자동 진단 스크립트 실행
```bash
node scripts/check_comcigan_proxy.mjs
# 다른 호스트 점검 시:
node scripts/check_comcigan_proxy.mjs --base-url https://bodock.753210.xyz
```
- 모든 엔드포인트가 HTTP 2xx + `application/json` + 유효한 JSON 본문을 반환하면 exit code `0`으로 종료합니다.
- HTTP 404 또는 HTML 응답이 감지되면 원인 메시지와 함께 exit code `1`로 종료합니다.

### 수동 `curl` 확인 예시
```bash
# 1) Health check
curl -i "https://bodock.753210.xyz/api/comcigan/health"

# 2) 학교 검색
curl -i "https://bodock.753210.xyz/api/comcigan/search?school=%EC%96%91%EB%8F%99%EC%A4%91%ED%95%99%EA%B5%90"

# 3) NEIS 코드 기반 시간표 조회
curl -i "https://bodock.753210.xyz/api/comcigan/by-neis?office=B10&neisCode=7081508&grade=1&class=1&offset=0"

# 4) 학교명 기반 시간표 조회
curl -i "https://bodock.753210.xyz/api/comcigan/by-school?region=%EC%84%9C%EC%9A%B8&school=%EC%96%91%EB%8F%99%EC%A4%91%ED%95%99%EA%B5%90&grade=1&class=1&offset=0"
```

---

## 5. 클라이언트 폴백 동작
컴시간 프록시가 404 또는 HTML 오류 페이지를 반환하더라도 Bo-dock 클라이언트는 JSON 파싱 예외를 내지 않고 상태를 기록한 뒤 **공식 NEIS 시간표 API(`hisTimetable`/`misTimetable`/`elsTimetable`)로 자동 폴백**하며, TimetableDock 상단에 `컴시간 서버 응답 없음(HTTP 404) — NEIS 데이터로 표시 중` 배지를 표시합니다.
