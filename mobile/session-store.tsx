import { createContext, useContext, useEffect, useRef, useState, type ReactNode } from 'react';

import { Alert } from 'react-native';

import { DriveError, driveAccess, fetchSnapshot } from './drive';
import { parseSnapshot, type Snapshot } from './snapshot';
import { strings as t } from './strings';

interface SessionStore {
  snapshot: Snapshot | null;
  busy: boolean;
  status: string;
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
  const operation = useRef(true);

  async function sync(interactive: boolean) {
    if (!driveAccess.authorize) return;
    const token = await driveAccess.authorize(interactive);
    if (!token) {
      if (!interactive) setStatus(t.reconnect);
      return;
    }
    const raw = await fetchSnapshot(token);
    if (raw === null) {
      setStatus(t.missing);
      return;
    }
    let next: Snapshot;
    try {
      next = parseSnapshot(raw);
    } catch {
      setStatus(t.invalid);
      return;
    }
    try {
      await driveAccess.saveSnapshot(raw);
    } catch {
      setStatus(t.localError);
      return;
    }
    setSnapshot(next);
  }

  function showSyncError(error: unknown) {
    if (error instanceof DriveError) {
      if (error.status === 401) { setStatus(t.reconnect); return; }
      if (error.status === 403) { setStatus(t.accessDenied); return; }
      if (error.status === 413) { setStatus(t.oversized); return; }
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
    setStatus('');
    void sync(true).catch(showSyncError).finally(finish);
  }

  function finish() {
    operation.current = false;
    setBusy(false);
  }

  useEffect(() => {
    async function load() {
      try {
        const raw = await driveAccess.readSnapshot();
        if (raw === null) return;
        setSnapshot(parseSnapshot(raw));
      } catch {
        setStatus(t.localError);
        return;
      }
      await sync(false).catch(showSyncError);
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
    <SessionContext.Provider value={{ snapshot, busy, status, refresh, clearLocalCopy }}>
      {children}
    </SessionContext.Provider>
  );
}
