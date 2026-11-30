import { useEffect, useRef, useState } from 'react';
import * as Updates from 'expo-updates';
import { AppState, StyleSheet, Text, View } from 'react-native';
import { SafeAreaView } from 'react-native-safe-area-context';

import { Action, useReaderTheme } from './Reader';
import { useSessions } from './session-store';
import { strings as t } from './strings';

export function UpdateNotice() {
  return Updates.isEnabled ? <EnabledUpdateNotice /> : null;
}

function EnabledUpdateNotice() {
  const { palette } = useReaderTheme();
  const { busy } = useSessions();
  const { isStartupProcedureRunning, isUpdatePending, isRestarting } = Updates.useUpdates();
  const fetching = useRef(false);
  const applying = useRef(false);
  const [reloadFailed, setReloadFailed] = useState(false);

  useEffect(() => {
    if (isStartupProcedureRunning || isUpdatePending) return;
    // Expo already checks on a cold start. Check again when returning to the app.
    let previousState = AppState.currentState;
    let active = true;

    async function check() {
      if (fetching.current) return;
      fetching.current = true;
      try {
        const result = await Updates.checkForUpdateAsync();
        if (active && AppState.currentState === 'active' && (result.isAvailable || result.isRollBackToEmbedded)) {
          await Updates.fetchUpdateAsync();
        }
      } catch {
        // A temporary network error can be retried during the next foreground check.
      } finally {
        fetching.current = false;
      }
    }

    const subscription = AppState.addEventListener('change', state => {
      const foregrounded = state === 'active' && (previousState === 'background' || previousState === 'inactive');
      previousState = state;
      if (foregrounded) void check();
    });
    return () => {
      active = false;
      subscription.remove();
    };
  }, [isStartupProcedureRunning, isUpdatePending]);

  async function applyUpdate() {
    if (busy || applying.current || isRestarting) return;
    applying.current = true;
    setReloadFailed(false);
    try {
      await Updates.reloadAsync();
    } catch {
      applying.current = false;
      setReloadFailed(true);
    }
  }

  if (!isUpdatePending) return null;

  return (
    <SafeAreaView edges={['top', 'left', 'right']} style={{ backgroundColor: palette.accentSurface }}>
      <View style={styles.banner}>
        <View style={styles.message}>
          <Text accessibilityLiveRegion="polite" style={[styles.title, { color: palette.accent }]}>
            {t.updateReady}
          </Text>
          {(busy || reloadFailed) && (
            <Text style={{ color: palette.ink }}>{busy ? t.applyAfterSync : t.updateReloadFailed}</Text>
          )}
        </View>
        <Action label={t.applyUpdate} onPress={() => { void applyUpdate(); }}
          disabled={busy || isRestarting} primary palette={palette} />
      </View>
    </SafeAreaView>
  );
}

const styles = StyleSheet.create({
  banner: { flexDirection: 'row', alignItems: 'center', gap: 12, paddingHorizontal: 18, paddingVertical: 6 },
  message: { flex: 1, gap: 2 },
  title: { fontSize: 14, fontWeight: '700' },
});
