import { createContext, useContext, useEffect, useRef, useState, type ReactNode } from 'react';

import { Alert } from 'react-native';

import { DriveError, driveAccess, fetchSnapshot, type SnapshotProgress } from './drive';
import { InvalidDriveData, orderedSnapshot, parseSnapshot, type CachedSession, type Snapshot } from './snapshot';
import { strings as t } from './strings';

interface SessionStore {
  snapshot: Snapshot | null;
  busy: boolean;
  status: string;
  progress: { completed: number; total: number } | null;
  refresh(): void;
  clearLocalCopy(): void;
}

const SessionContext = createContext<SessionStore | null>(null);

export function useSessions() {
  const store = useContext(SessionContext);
  if (!store) throw new Error('SessionProvider is missing');
  return store;
}

export function SessionProvider({ children }: { children: ReactNode }) {
  const [snapshot, setSnapshot] = useState<Snapshot | null>(null);
  const [busy, setBusy] = useState(true);
  const [status, setStatus] = useState('');
  const [progress, setProgress] = useState<SessionStore['progress']>(null);
  const operation = useRef(true);

  async function sync() {
    if (!driveAccess.authorize) return;
    const token = await driveAccess.authorize(true);
    if (!token) {
      setStatus('');
      return;
    }

    const saved = new Map(snapshot?.sessions.map(session => [session.id, session]));
    const pending = new Map<string, CachedSession>();
    let exportedAt = snapshot?.exportedAt;
    let writer: Promise<void> | undefined;
    let checkpointError = false;

    async function writeCheckpoints() {
      try {
        while (pending.size > 0) {
          // Coalesce nearby responses because the native store replaces one atomic file.
          await new Promise(resolve => setTimeout(resolve, 150));
          if (pending.size === 0) break;
          for (const [id, session] of pending) saved.set(id, session);
          pending.clear();
          const checkpoint = orderedSnapshot(exportedAt!, [...saved.values()], true);
          await driveAccess.saveSnapshot(JSON.stringify(checkpoint));
          setSnapshot(checkpoint);
        }
      } catch {
        checkpointError = true;
        pending.clear();
      } finally {
        writer = undefined;
      }
    }

    function showProgress(event: SnapshotProgress) {
      if (event.phase === 'checking') {
        setProgress(null);
        setStatus(t.checking);
        return;
      }
      const { completed, total, session } = event;
      setProgress({ completed, total });
      setStatus(t.downloading(completed, total));
      if (session && !checkpointError) {
        exportedAt ??= event.exportedAt;
        pending.set(session.id, session);
        writer ??= writeCheckpoints();
      }
    }

    let next: Snapshot | null;
    try {
      try {
        next = await fetchSnapshot(token, snapshot, showProgress);
        if (next && next !== snapshot) {
          // The final snapshot already contains any pending conversations.
          pending.clear();
          setProgress(null);
          setStatus(t.saving);
        }
      } finally {
        await writer;
      }
    } catch (error) {
      if (!checkpointError) throw error;
      setStatus(t.localError);
      return;
    }
    if (checkpointError) {
      setStatus(t.localError);
      return;
    }
    if (next === null) {
      setStatus(t.missing);
      return;
    }
    if (next === snapshot) {
      setStatus(t.upToDate);
      return;
    }
    try {
      await driveAccess.saveSnapshot(JSON.stringify(next));
    } catch {
      setStatus(t.localError);
      return;
    }
    setSnapshot(next);
    setStatus(t.synced);
  }

  function showSyncError(error: unknown) {
    if (error instanceof InvalidDriveData) { setStatus(t.invalid); return; }
    if (error instanceof DriveError) {
      if (error.status === 401) { setStatus(t.reconnect); return; }
      if (error.status === 403) { setStatus(t.accessDenied); return; }
    }
    if (error instanceof Error && 'code' in error && error.code === 'AUTH_FAILED') {
      setStatus(t.accessDenied);
    } else {
      setStatus(t.offline);
    }
  }

  function refresh() {
    if (operation.current) return;
    operation.current = true;
    setBusy(true);
    setStatus(t.checking);
    void sync().catch(showSyncError).finally(finish);
  }

  function finish() {
    operation.current = false;
    setProgress(null);
    setBusy(false);
  }

  useEffect(() => {
    async function load() {
      try {
        const raw = await driveAccess.readSnapshot();
        if (raw === null) return;
        const stored = parseSnapshot(raw);
        setSnapshot(stored);
        if (stored?.partial) setStatus(t.resumeSync);
      } catch {
        setStatus(t.localError);
        return;
      }
    }
    void load().finally(finish);
  }, []);

  function clearLocalCopy() {
    Alert.alert(t.clearTitle, t.clearBody, [
      { text: t.cancel, style: 'cancel' },
      {
        text: t.clear, style: 'destructive', onPress: () => {
          if (operation.current) return;
          operation.current = true;
          setBusy(true);
          void driveAccess.clearSnapshot().then(() => {
            setSnapshot(null);
            setStatus('');
          }).catch(() => setStatus(t.localError)).finally(finish);
        },
      },
    ]);
  }

  return (
    <SessionContext.Provider value={{ snapshot, busy, status, progress, refresh, clearLocalCopy }}>
      {children}
    </SessionContext.Provider>
  );
}
