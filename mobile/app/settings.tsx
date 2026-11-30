import Constants from 'expo-constants';
import * as Updates from 'expo-updates';
import { Platform, ScrollView, StyleSheet, Text, View } from 'react-native';
import { SafeAreaView } from 'react-native-safe-area-context';

import { Action, useReaderTheme } from '../Reader';
import { driveAccess } from '../drive-access';
import { useSessions } from '../session-store';
import { strings as t } from '../strings';

const dateFormat = new Intl.DateTimeFormat(undefined, { dateStyle: 'medium', timeStyle: 'short' });

export default function Settings() {
  const { palette } = useReaderTheme();
  const { snapshot, busy, clearLocalCopy } = useSessions();
  const config = Constants.expoConfig;
  const update = Updates.isEnabled
    ? Updates.isEmbeddedLaunch ? t.embeddedUpdate : t.otaUpdate
    : t.updatesUnavailable;
  const fields: (readonly [string, string | number | null | undefined])[] = [
    [t.appVersion, config?.version],
    ...(Platform.OS === 'android' ? [[t.buildNumber, config?.android?.versionCode] as const] : []),
    [t.updateChannel, Updates.channel],
    [t.runtimeVersion, Updates.runtimeVersion],
    [t.currentUpdate, update],
  ];
  if (Updates.isEnabled && !Updates.isEmbeddedLaunch) {
    if (Updates.createdAt) fields.push([t.updateDate, dateFormat.format(Updates.createdAt)]);
    if (Updates.updateId) fields.push([t.updateId, Updates.updateId]);
  }

  return (
    <SafeAreaView edges={['bottom', 'left', 'right']} style={[styles.screen, { backgroundColor: palette.background }]}>
      <ScrollView contentContainerStyle={styles.content}>
        <View style={styles.section}>
          <Text accessibilityRole="header" style={[styles.heading, { color: palette.ink }]}>{t.about}</Text>
          <View style={[styles.card, { backgroundColor: palette.surface, borderColor: palette.border }]}>
            {fields.map(([label, value], index) => (
              <View key={label} style={[styles.row, index > 0 && {
                borderTopWidth: StyleSheet.hairlineWidth, borderColor: palette.border,
              }]}>
                <Text style={[styles.label, { color: palette.muted }]}>{label}</Text>
                <Text selectable style={[styles.value, { color: palette.ink }]}>{value ?? '—'}</Text>
              </View>
            ))}
          </View>
        </View>
        {driveAccess.authorize && (
          <View style={styles.section}>
            <Text accessibilityRole="header" style={[styles.heading, { color: palette.ink }]}>{t.localData}</Text>
            <View style={styles.actions}>
              <Action label={t.clear} onPress={clearLocalCopy} disabled={busy || !snapshot} palette={palette} />
            </View>
          </View>
        )}
      </ScrollView>
    </SafeAreaView>
  );
}

const styles = StyleSheet.create({
  screen: { flex: 1 },
  content: { padding: 18, gap: 24 },
  section: { gap: 10 },
  heading: { fontSize: 18, fontWeight: '700' },
  card: { borderRadius: 12, borderWidth: StyleSheet.hairlineWidth },
  row: { paddingVertical: 11, paddingHorizontal: 14, gap: 4 },
  label: { fontSize: 13 },
  value: { fontSize: 16, fontWeight: '600' },
  actions: { alignItems: 'flex-start' },
});
