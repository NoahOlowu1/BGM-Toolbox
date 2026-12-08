import { isTauri } from '@tauri-apps/api/core';
import { check } from '@tauri-apps/plugin-updater';
import { relaunch } from '@tauri-apps/plugin-process';
import { useState } from 'react';
import { getErrorMessage } from '@/lib/supabase';

export function UpdaterControl() {
  const [update, setUpdate] = useState<Awaited<ReturnType<typeof check>>>(null);
  const [status, setStatus] = useState('');
  const [busy, setBusy] = useState(false);
  const [failed, setFailed] = useState(false);

  if (!isTauri()) return null;

  async function checkForUpdates() {
    setBusy(true);
    setFailed(false);
    setStatus('Suche nach Updates …');
    try {
      const available = await check();
      setUpdate(available);
      setStatus(available ? `Version ${available.version} verfügbar.` : 'Die App ist aktuell.');
    } catch (error) {
      setUpdate(null);
      setFailed(true);
      setStatus(`Updateprüfung fehlgeschlagen: ${getErrorMessage(error)}`);
    } finally {
      setBusy(false);
    }
  }

  async function installUpdate() {
    if (!update) return;
    setBusy(true);
    setFailed(false);
    setStatus(`Installiere Version ${update.version} …`);
    try {
      await update.downloadAndInstall();
      await relaunch();
    } catch (error) {
      setFailed(true);
      setStatus(`Update konnte nicht installiert werden: ${getErrorMessage(error)}`);
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="flex items-center gap-2">
      <button
        type="button"
        onClick={() => void checkForUpdates()}
        disabled={busy}
        className="rounded-lg border border-slate-300 px-3 py-2 text-sm text-slate-700 hover:bg-slate-50 disabled:opacity-50"
      >
        {busy ? 'Bitte warten …' : 'Updates'}
      </button>
      {update && (
        <button
          type="button"
          onClick={() => void installUpdate()}
          disabled={busy}
          className="rounded-lg bg-teal-700 px-3 py-2 text-sm font-medium text-white hover:bg-teal-800 disabled:opacity-50"
        >
          Version {update.version} installieren
        </button>
      )}
      {status && (
        <span role="status" aria-live="polite" className={`max-w-48 truncate text-xs ${failed ? 'text-red-700' : 'text-slate-600'}`}>
          {status}
        </span>
      )}
    </div>
  );
}
