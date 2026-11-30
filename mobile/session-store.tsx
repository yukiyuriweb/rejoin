import { createContext, useContext, useEffect, useRef, useState, type ReactNode } from 'react';

import { Alert } from 'react-native';

import { DriveError, driveAccess, fetchSnapshot } from './drive';
import { InvalidDriveData, parseSnapshot, type Snapshot } from './snapshot';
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

  async function sync() {
    if (!driveAccess.authorize) return;
    const token = await driveAccess.authorize(true);
    if (!token) return;

    const next = await fetchSnapshot(token, snapshot);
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
    setStatus('');
    void sync().catch(showSyncError).finally(finish);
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
