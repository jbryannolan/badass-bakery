import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { describe, it } from 'node:test';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import path from 'node:path';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const migration = readFileSync(
  path.join(root, 'supabase/migrations/20270101010000_lock_down_public_access.sql'),
  'utf8'
);
const verifySql = readFileSync(path.join(root, 'supabase/verify_rls.sql'), 'utf8');
const app = readFileSync(path.join(root, 'src/App.jsx'), 'utf8');

describe('RLS lockdown migration', () => {
  it('drops the permissive bakery policies and reseals grants', () => {
    assert.match(migration, /Allow all access to orders/);
    assert.match(migration, /Allow all access to items/);
    assert.match(migration, /Allow all access to settings/);
    assert.match(migration, /revoke all on table public\.orders from public, anon, authenticated/);
    assert.match(migration, /revoke all on table public\.items from public, anon, authenticated/);
    assert.match(migration, /revoke all on table public\.settings from public, anon, authenticated/);
    assert.match(migration, /grant execute on function public\.place_order\(jsonb\) to anon, authenticated, service_role/);
    assert.match(migration, /security definer/);
    assert.match(migration, /set search_path = ''/);
    assert.match(migration, /with check \(\(select auth\.uid\(\)\) = id\)/);
    assert.match(migration, /item_photos_admin_update/);
    assert.match(migration, /increment_keepalive/);
  });

  it('keeps the verification script read-only', () => {
    const statements = verifySql
      .split('\n')
      .filter((line) => !line.trim().startsWith('--'))
      .join('\n');
    assert.doesNotMatch(statements, /^\s*(insert|update|delete|drop|alter|grant|revoke|truncate)\b/im);
    assert.match(verifySql, /PASS: permissive bakery policies are gone/);
  });

  it('places orders through the RPC instead of a table insert', () => {
    assert.match(app, /supabase\.rpc\('place_order'/);
    assert.doesNotMatch(app, /\.from\('orders'\)\s*\.insert/);
    assert.match(app, /supabase\.rpc\('get_my_orders'/);
    assert.match(app, /supabase\.rpc\('current_user_is_admin'/);
    assert.match(app, /sendOrderEmails\(inserted\.id\)/);
    assert.match(app, /kind: 'new_order'/);
  });
});

describe('local RLS database checks', () => {
  it('applies the migration twice on a throwaway database', { skip: !hasPsql() }, () => {
    const result = spawnSync('bash', [path.join(root, 'scripts/test-rls-local.sh')], {
      encoding: 'utf8',
    });
    assert.equal(result.status, 0, result.stdout + result.stderr);
    assert.match(result.stdout, /Local RLS migration checks passed/);
  });
});

function hasPsql() {
  const result = spawnSync('psql', ['--version'], { encoding: 'utf8' });
  return result.status === 0;
}
