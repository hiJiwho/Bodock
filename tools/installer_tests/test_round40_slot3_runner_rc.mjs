import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const repoRoot = path.resolve(__dirname, '..', '..');

test('S3-03: Windows Runner.rc preserves functional ProductName=Bo-dock while displaying FileDescription=Bodock', () => {
  const rc = fs.readFileSync(
    path.join(repoRoot, 'apps/bodock_class/windows/runner/Runner.rc'),
    'utf8',
  );
  // Functional identifiers used by Windows path_provider_windows / shared_preferences_windows
  assert.match(rc, /VALUE\s+"CompanyName",\s+"com\.launcher3"/);
  assert.match(rc, /VALUE\s+"ProductName",\s+"Bo-dock"/);
  assert.match(rc, /VALUE\s+"InternalName",\s+"Bo-dock"/);
  assert.match(rc, /VALUE\s+"OriginalFilename",\s+"Bo-dock\.exe"/);
  // User-facing display description
  assert.match(rc, /VALUE\s+"FileDescription",\s+"Bodock"/);
});
