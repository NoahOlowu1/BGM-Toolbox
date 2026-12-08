import {demoStorageKey} from '@/lib/demoStorage';

const DEMO_KEYS = [
  'bgm-toolbox-planning-demo-v1',
  'bgm-staff-portal-v1',
  'bgm-inapp-surveys-v1',
  'bgm-dismissed-signals-v1',
  'feedback-counts',
  'workload-counts',
  'measure-ideas-v1',
  'bgm-cases-v1',
  'bgm-legacy-checks-v1',
] as const;

export function detectPiiWarning(text: string): string | null {
  const value = text.trim();
  if (!value) return null;
  if (/[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}/.test(value)) {
    return 'Hinweis: Der Text enthält eine E-Mail-Adresse. Bitte entferne personenbezogene Angaben vor dem anonymen Absenden.';
  }
  if (/(?:\+41|0041|0)\s?(?:\d[\s./-]?){8,11}\d/.test(value)) {
    return 'Hinweis: Der Text enthält eine Telefonnummer. Bitte keine direkten Kontaktdaten eintragen.';
  }
  if (/\b(Herr|Herrn|Frau)\s+[A-ZÄÖÜ][a-zäöüß]{2,}/.test(value)) {
    return 'Hinweis: Der Text scheint Namen («Herr/Frau …») zu enthalten. Bitte formuliere Rückmeldungen ohne Klarnamen.';
  }
  return null;
}

export function exportDemoBackup(): void {
  const payload: Record<string, unknown> = {
    app: 'BGM-Toolbox',
    exportedAt: new Date().toISOString(),
    storage: {},
  };
  const storageObj = payload.storage as Record<string, unknown>;
  for (const key of DEMO_KEYS) {
    try {
      const raw = localStorage.getItem(demoStorageKey(key));
      storageObj[key] = raw ? JSON.parse(raw) : null;
    } catch {
      storageObj[key] = null;
    }
  }
  downloadFile(
    `BGM-Toolbox-Backup-${new Date().toISOString().slice(0, 10)}.json`,
    JSON.stringify(payload, null, 2),
    'application/json;charset=utf-8'
  );
}

export async function importDemoBackup(file: File): Promise<void> {
  const raw = await file.text();
  const parsed = JSON.parse(raw) as { app?: string; storage?: Record<string, unknown> };
  if (parsed?.app !== 'BGM-Toolbox' || !parsed.storage || typeof parsed.storage !== 'object') {
    throw new Error('Ungültige Backup-Datei. Bitte eine BGM-Toolbox-JSON-Sicherung wählen.');
  }
  for (const key of DEMO_KEYS) {
    const val = parsed.storage[key];
    if (val === null || val === undefined) localStorage.removeItem(demoStorageKey(key));
    else localStorage.setItem(demoStorageKey(key), JSON.stringify(val));
  }
}

export function resetDemoStorage(): void {
  for (const key of DEMO_KEYS) {
    try { localStorage.removeItem(demoStorageKey(key)); } catch { /* ignore */ }
  }
}

export function downloadFile(filename: string, content: string, mime: string): void {
  const blob = new Blob([content], { type: mime });
  const url = URL.createObjectURL(blob);
  const a = document.createElement('a');
  a.href = url;
  a.download = filename;
  document.body.appendChild(a);
  a.click();
  a.remove();
  URL.revokeObjectURL(url);
}
