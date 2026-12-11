// Copilot CLI agentStop hook: records which session a WezTerm pane is running.
//
// wezterm.lua tags every Copilot pane it builds from workspaces.json with DOTFILES_TAB,
// DOTFILES_PANE and DOTFILES_WS_JSON. After each reply this hook compares the pane's
// current session (its name, or its ID when unnamed) with the one in workspaces.json.
// When they differ it rewrites that pane's "session" and commits workspaces.json,
// folding consecutive autosaves into one commit until that commit is pushed.
//
// WezTerm runs on Windows and reads the Windows clone, so WSL sessions write and commit
// there too, using git.exe through WSL interop.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFileSync, spawnSync } from 'node:child_process';

const SUBJECT = 'wezterm: autosave pane sessions';
const copilotHome = process.env.COPILOT_HOME || path.join(os.homedir(), '.copilot');
const logPath = path.join(copilotHome, 'logs', 'pane-autosave.log');

function log(msg) {
  try {
    fs.appendFileSync(logPath, `${new Date().toISOString()} ${msg}\n`);
  } catch {}
}

const isWsl = process.platform === 'linux' && /microsoft/i.test(os.release());

// On WSL, run Windows git against the Windows clone. WSL git on /mnt/c is slow and sees
// spurious line-ending and file-mode changes.
function git(repoDir, args) {
  const exe = isWsl ? 'git.exe' : 'git';
  const dir = isWsl ? execFileSync('wslpath', ['-w', repoDir], { encoding: 'utf8' }).trim() : repoDir;
  return spawnSync(exe, ['-C', dir, ...args], {
    encoding: 'utf8',
    cwd: isWsl ? '/mnt/c' : undefined,
  });
}

function sessionLabel(sessionId) {
  try {
    const yaml = fs.readFileSync(path.join(copilotHome, 'session-state', sessionId, 'workspace.yaml'), 'utf8');
    const m = yaml.match(/^name:[ \t]*(.+?)[ \t]*$/m);
    const name = m && m[1].replace(/^(["'])(.*)\1$/, '$2');
    // Auto-generated titles also live in `name:`; only names set via /rename count.
    const userNamed = /^user_named:[ \t]*true[ \t]*$/m.test(yaml);
    if (userNamed && name && name !== 'null') return { value: name, named: true };
  } catch {}
  return { value: sessionId, named: false };
}

function sleep(ms) {
  Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, ms);
}

function withLock(lockPath, fn) {
  for (let i = 0; i < 100; i++) {
    try {
      fs.mkdirSync(lockPath);
      try {
        return fn();
      } finally {
        fs.rmSync(lockPath, { recursive: true, force: true });
      }
    } catch (err) {
      if (err.code !== 'EEXIST') throw err;
      try {
        if (Date.now() - fs.statSync(lockPath).mtimeMs > 30_000) fs.rmSync(lockPath, { recursive: true, force: true });
      } catch {}
      sleep(100);
    }
  }
  throw new Error(`timed out waiting for ${lockPath}`);
}

function findPane(ws, tabTitle, paneIndex) {
  const tab = (ws.tabs || []).find((t) => t.title === tabTitle);
  const pane = tab && (tab.panes || [])[paneIndex - 1];
  return pane && pane.type === 'copilot' ? pane : null;
}

function commit(repoDir, file, line) {
  if (git(repoDir, ['diff', '--quiet', 'HEAD', '--', file]).status === 0) return 'nothing to commit';

  // Fold into the previous autosave unless a remote-tracking branch already contains it.
  // Uses locally known remote refs only; it never fetches.
  const head = git(repoDir, ['log', '-1', '--format=%s%x00%b']).stdout || '';
  const [subject, body = ''] = head.split('\0');
  const remotes = git(repoDir, ['branch', '-r', '--contains', 'HEAD']);
  const pushed = remotes.status !== 0 || remotes.stdout.trim() !== '';
  const amend = subject.trim() === SUBJECT && !pushed;

  const key = line.slice(0, line.indexOf(':'));
  const lines = amend ? body.split('\n').filter((l) => l.startsWith('- ') && !l.startsWith(`${key}:`)) : [];
  lines.push(line);

  const res = git(repoDir, ['commit', '--quiet', ...(amend ? ['--amend'] : []), '-m', SUBJECT, '-m', lines.join('\n'), '--only', '--', file]);
  if (res.status !== 0) throw new Error(`git commit failed: ${res.stderr || res.stdout}`);
  return amend ? 'amended autosave commit' : 'created autosave commit';
}

function main() {
  const { DOTFILES_TAB: tabTitle, DOTFILES_PANE: paneRaw, DOTFILES_WS_JSON: wsRaw } = process.env;
  const paneIndex = Number(paneRaw);
  if (!tabTitle || !paneIndex || !wsRaw) return;

  let payload = {};
  try {
    payload = JSON.parse(fs.readFileSync(0, 'utf8') || '{}');
  } catch {}
  const sessionId = payload.sessionId || payload.session_id;
  if (!sessionId) return;

  const wsLink = isWsl ? execFileSync('wslpath', ['-u', wsRaw.replace(/\//g, '\\')], { encoding: 'utf8' }).trim() : wsRaw;
  const wsPath = fs.realpathSync(wsLink);
  const repoFile = path.basename(wsPath);
  const repoDir = path.dirname(wsPath);
  const label = sessionLabel(sessionId);

  // Fast path: most turns change nothing, so skip the lock and git entirely.
  const current = findPane(JSON.parse(fs.readFileSync(wsPath, 'utf8')), tabTitle, paneIndex);
  if (!current || current.session === label.value) return;

  withLock(path.join(repoDir, '.workspaces.json.lock'), () => {
    const raw = fs.readFileSync(wsPath, 'utf8');
    const ws = JSON.parse(raw);
    const pane = findPane(ws, tabTitle, paneIndex);
    if (!pane || pane.session === label.value) return;

    // Hand edits that aren't committed yet would be swept into the autosave commit.
    const dirtyBefore = git(repoDir, ['diff', '--quiet', 'HEAD', '--', repoFile]).status !== 0;

    const previous = pane.session;
    pane.session = label.value;
    ws.copilot_sessions = ws.copilot_sessions || {};
    if (label.named && !ws.copilot_sessions[label.value]) {
      const tab = ws.tabs.find((t) => t.title === tabTitle);
      const home = os.homedir();
      const cwd = isWsl && payload.cwd?.startsWith(home) ? `~${payload.cwd.slice(home.length)}` : payload.cwd;
      ws.copilot_sessions[label.value] = {
        os: isWsl ? 'wsl' : tab.os || 'windows',
        cwd: cwd || tab.cwd,
        name: label.value,
        description: label.value,
      };
    }

    const tmp = `${wsPath}.tmp-${process.pid}`;
    fs.writeFileSync(tmp, JSON.stringify(ws, null, 2) + (raw.endsWith('\n') ? '\n' : ''));
    fs.renameSync(tmp, wsPath);

    const line = `- ${tabTitle} pane ${paneIndex}: ${label.value}`;
    const outcome = dirtyBefore ? 'skipped commit (workspaces.json had uncommitted edits)' : commit(repoDir, repoFile, line);
    log(`${tabTitle} pane ${paneIndex}: ${previous} -> ${label.value} (${outcome})`);
  });
}

try {
  main();
} catch (err) {
  log(`error: ${err.stack || err}`);
}
