# web_modules
모듈 1개 = 사이트 1개 (Flutter Web, Cloudflare Pages 무료).
- `./build_web_module.sh first calculator` → `out/first-calculator/` (wrangler.toml·_headers·_redirects 포함)
- `./build_web_module.sh --all-scaffold` → `generated/` 에 전체 스캐폴드만 생성(빌드 X)
- 배포: `npx wrangler pages deploy out/first-calculator --project-name bodock-mod-first-calculator`
- 경고: dart:io 의존 모듈은 웹에서 런타임 제한. `generated/`, `out/`은 .gitignore 대상.
