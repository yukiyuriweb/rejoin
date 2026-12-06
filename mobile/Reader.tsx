import { memo, useDeferredValue, useRef, useState, type ReactNode, type Ref } from 'react';
import {
  ActivityIndicator, FlatList, Pressable, SectionList,
  StyleSheet, Text, TextInput, View, useColorScheme, type TextStyle,
} from 'react-native';
import { Renderer, useMarkdown } from 'react-native-marked';
import { useLocalSearchParams, useRouter } from 'expo-router';
import { SafeAreaView } from 'react-native-safe-area-context';
import Svg, { Circle, Path } from 'react-native-svg';

import { driveAccess } from './drive';
import { useSessions } from './session-store';
import { toolNames, toolTitles, type Message, type Session } from './snapshot';
import { strings as t } from './strings';

type Filter = 'all' | 'active' | 'archived';

const colors = {
  light: {
    background: '#f5f7fa', surface: '#ffffff', ink: '#14212d', muted: '#536472',
    border: '#d6e0e7', control: '#e9eef2', accent: '#006358', accentSurface: '#e1f4ef',
  },
  dark: {
    background: '#101820', surface: '#19242e', ink: '#edf3f8', muted: '#b0c1cb',
    border: '#334651', control: '#1d2933', accent: '#8fdbc8', accentSurface: '#193e38',
  },
};

type Palette = typeof colors.light;

const exportDateFormat = new Intl.DateTimeFormat(undefined, { month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' });

function HeaderIcon({ name, color }: { name: 'search' | 'refresh' | 'settings'; color: string }) {
  return (
    <Svg width={20} height={20} viewBox="0 0 24 24" aria-hidden>
      {name === 'search' && <>
        <Circle cx={10.5} cy={10.5} r={5.75} fill="none" stroke={color} strokeWidth={1.8} />
        <Path d="m15 15 4 4" stroke={color} strokeWidth={1.8} strokeLinecap="round" />
      </>}
      {name === 'refresh' && <Path d="M20 4v5h-5m4.8 0a8 8 0 1 0 0 6" fill="none"
        stroke={color} strokeWidth={1.8} strokeLinecap="round" strokeLinejoin="round" />}
      {name === 'settings' && <>
        <Circle cx={12} cy={12} r={3} fill="none" stroke={color} strokeWidth={1.8} />
        <Path d="M9 3h6l.5 2.5 2 .9 2.2-.8 2.2 3.8-1.8 1.7v2l1.8 1.7-2.2 3.8-2.2-.8-2 .9-.5 2.5H9l-.5-2.5-2-.9-2.2.8-2.2-3.8L4 13.1v-2L2.1 9.4l2.2-3.8 2.2.8 2-.9z"
          fill="none" stroke={color} strokeWidth={1.6} strokeLinejoin="round" />
      </>}
    </Svg>
  );
}

function PinIcon({ color }: { color: string }) {
  return (
    <Svg width={14} height={14} viewBox="0 0 24 24" aria-hidden style={styles.pinIcon}>
      <Path d="M16 3v5l2 2v2h-5v7l-1 2-1-2v-7H6v-2l2-2V3z" fill={color} />
    </Svg>
  );
}

class ConversationRenderer extends Renderer {
  image(_uri: string, alt?: string): ReactNode {
    return this.text(alt ?? '');
  }

  link(children: string | ReactNode[], _href: string, style?: TextStyle): ReactNode {
    return this.text(children, style);
  }

  linkImage(_href: string, _uri: string, alt?: string): ReactNode {
    return this.text(alt ?? '');
  }
}

const markdownRenderer = new ConversationRenderer();

const ConversationText = memo(function ConversationText({ text, dark }: { text: string; dark: boolean }) {
  const elements = useMarkdown(text, { colorScheme: dark ? 'dark' : 'light', renderer: markdownRenderer });
  return <>{elements}</>;
});

export function Action({ label, onPress, disabled, primary, palette }: {
  label: string;
  onPress: () => void;
  disabled?: boolean;
  primary?: boolean;
  palette: Palette;
}) {
  return (
    <Pressable accessibilityRole="button" onPress={onPress} disabled={disabled}
      style={({ pressed }) => [
        styles.action,
        { backgroundColor: primary ? palette.accentSurface : palette.surface, borderColor: palette.border },
        (pressed || disabled) && styles.dim,
      ]}>
      <Text style={[styles.actionText, { color: primary ? palette.accent : palette.ink }]}>{label}</Text>
    </Pressable>
  );
}

function MessageCard({ message, palette, dark }: { message: Message; palette: Palette; dark: boolean }) {
  if (message.role === 'tools') {
    return <Text style={[styles.toolCalls, { color: palette.muted }]}>{t.tools(message.count)}</Text>;
  }
  const user = message.role === 'user';
  return (
    <View style={[styles.message, { backgroundColor: user ? palette.accentSurface : palette.surface }]}>
      <Text style={[styles.messageRole, { color: user ? palette.accent : palette.muted }]}>
        {user ? t.user : t.assistant}
      </Text>
      {user
        ? <Text selectable style={[styles.messageText, { color: palette.ink }]}>{message.text}</Text>
        : <ConversationText text={message.text} dark={dark} />}
    </View>
  );
}

function Transcript({ session, palette, dark, listRef, onContentSizeChange, onScrollBeginDrag }: {
  session: Session;
  palette: Palette;
  dark: boolean;
  listRef: Ref<FlatList<Message>>;
  onContentSizeChange(): void;
  onScrollBeginDrag(): void;
}) {
  return (
    <FlatList
      ref={listRef}
      data={session.messages}
      keyExtractor={(_, index) => String(index)}
      contentContainerStyle={styles.transcript}
      onContentSizeChange={onContentSizeChange}
      onScrollBeginDrag={onScrollBeginDrag}
      ListHeaderComponent={
        <View style={styles.transcriptHeader}>
          <Text accessibilityRole="header" selectable style={[styles.title, { color: palette.ink }]}>
            {session.title}
          </Text>
          <Text style={[styles.meta, { color: palette.muted }]}>
            {toolNames[session.tool]} · {new Date(session.updated).toLocaleString()}
          </Text>
        </View>
      }
      ListEmptyComponent={session.transcriptUnavailable
        ? <Text style={[styles.empty, { color: palette.muted }]}>{t.transcriptUnavailable}</Text>
        : undefined}
      renderItem={({ item }) => <MessageCard message={item} palette={palette} dark={dark} />}
    />
  );
}

export function useReaderTheme() {
  const dark = useColorScheme() === 'dark';
  return { dark, palette: dark ? colors.dark : colors.light };
}

export function ConversationScreen() {
  const { id } = useLocalSearchParams<{ id: string }>();
  const { snapshot, busy } = useSessions();
  const { dark, palette } = useReaderTheme();
  const router = useRouter();
  const session = snapshot?.sessions.find(item => item.id === id);
  const transcript = useRef<FlatList<Message>>(null);
  const followEnd = useRef(false);

  function scrollToEnd() {
    transcript.current?.getNativeScrollRef()?.scrollToEnd({ animated: false });
  }

  function goBack() {
    if (router.canGoBack()) router.back();
    else router.replace('/');
  }

  return (
    <SafeAreaView style={[styles.screen, { backgroundColor: palette.background }]}>
      <View style={[styles.bar, { borderColor: palette.border }]}>
        <Action label={t.back} onPress={goBack} palette={palette} />
        {!!session?.messages.length && (
          <Action label={t.jumpToEnd} onPress={() => {
            followEnd.current = true;
            scrollToEnd();
          }} palette={palette} />
        )}
      </View>
      {session && <Transcript session={session} palette={palette} dark={dark} listRef={transcript}
        onContentSizeChange={() => {
          // The virtualized list can resize as it measures the last messages.
          if (followEnd.current) scrollToEnd();
        }}
        onScrollBeginDrag={() => { followEnd.current = false; }} />}
      {!session && (busy ? <ActivityIndicator color={palette.accent} /> : (
        <Text style={[styles.empty, styles.list, { color: palette.muted }]}>{t.sessionMissing}</Text>
      ))}
    </SafeAreaView>
  );
}

export function Reader({ tool }: { tool: Session['tool'] }) {
  const { palette } = useReaderTheme();
  const { snapshot, busy, status, progress, refresh } = useSessions();
  const router = useRouter();
  const [query, setQuery] = useState('');
  const [filter, setFilter] = useState<Filter>('all');
  const search = useDeferredValue(query.trim().normalize('NFKC').toLocaleLowerCase());
  const canSync = !!driveAccess.authorize;
  const exportLabel = snapshot ? t.updated(exportDateFormat.format(new Date(snapshot.exportedAt))) : '';
  const subtitle = status || (exportLabel && (canSync ? exportLabel : `${exportLabel} · ${t.preview}`));

  function containsSearch(text: string) {
    return text.normalize('NFKC').toLocaleLowerCase().includes(search);
  }

  const toolSessions = snapshot?.sessions.filter(session => session.tool === tool) ?? [];
  const sessions = toolSessions.filter(session =>
    (filter === 'all' || (filter === 'archived') === session.isArchived)
    && (!search || containsSearch(session.title) || containsSearch(toolNames[session.tool])
      || session.messages.some(message => message.role !== 'tools' && containsSearch(message.text))),
  );
  const pinned = sessions.filter(session => session.isPinned && !session.isArchived);
  const unpinned = sessions.filter(session => !(session.isPinned && !session.isArchived));
  const sections = pinned.length
    ? [
      { key: 'pinned', title: t.pinned, data: pinned },
      ...(unpinned.length ? [{ key: 'sessions', title: t.sessions, data: unpinned }] : []),
    ]
    : unpinned.length
      ? [{ key: 'sessions', title: '', data: unpinned }]
      : [];

  return (
    <SafeAreaView edges={['top', 'left', 'right']} style={[styles.screen, { backgroundColor: palette.background }]}>
      <View style={styles.header}>
        <View style={styles.headerTitle}>
          <Text accessibilityRole="header" style={[styles.largeTitle, { color: palette.ink }]}>{toolTitles[tool]}</Text>
          <View style={styles.headerActions}>
            {snapshot ? (
              <Pressable accessibilityRole="button" accessibilityLabel={t.refresh} accessibilityState={{ busy }}
                disabled={busy || !canSync} onPress={refresh} style={({ pressed }) => [styles.iconButton,
                  { backgroundColor: palette.surface, borderColor: palette.border }, (pressed || !canSync) && styles.dim]}>
                {busy ? <ActivityIndicator color={palette.accent} /> : <HeaderIcon name="refresh" color={palette.ink} />}
              </Pressable>
            ) : busy && <ActivityIndicator color={palette.accent} />}
            <Pressable accessibilityRole="button" accessibilityLabel={t.settings}
              onPress={() => router.push('/settings')} style={({ pressed }) => [styles.iconButton,
                { backgroundColor: palette.surface, borderColor: palette.border }, pressed && styles.dim]}>
              <HeaderIcon name="settings" color={palette.ink} />
            </Pressable>
          </View>
        </View>
        {subtitle ? <Text accessibilityLiveRegion="polite" style={[styles.meta, { color: status ? palette.ink : palette.muted }]}>{subtitle}</Text> : null}
        {progress && (
          <View accessibilityRole="progressbar"
            aria-valuemin={0} aria-valuemax={progress.total} aria-valuenow={progress.completed}
            style={[styles.progressTrack, { backgroundColor: palette.control }]}>
            <View style={[styles.progressFill, {
              backgroundColor: palette.accent, width: `${progress.completed / progress.total * 100}%`,
            }]} />
          </View>
        )}
        {!snapshot && !busy && <View style={styles.connect}>
          <Action label={t.connect} onPress={refresh} primary disabled={!canSync} palette={palette} />
        </View>}
      </View>
      {snapshot ? (
        <>
          <View style={styles.controls}>
            <View style={[styles.search, { backgroundColor: palette.surface, borderColor: palette.border }]}>
              <HeaderIcon name="search" color={palette.muted} />
              <TextInput
                accessibilityLabel={t.search}
                placeholder={t.search}
                placeholderTextColor={palette.muted}
                value={query}
                onChangeText={setQuery}
                returnKeyType="search"
                style={[styles.searchInput, { color: palette.ink }]}
              />
            </View>
            <View style={[styles.segments, { backgroundColor: palette.control }]}>
              {(['all', 'active', 'archived'] as const).map(value => (
                <Pressable key={value} accessibilityRole="button" aria-pressed={filter === value}
                  onPress={() => setFilter(value)}
                  style={[styles.filter, filter === value && { backgroundColor: palette.surface, borderColor: palette.border }]}>
                  <Text style={[styles.filterText, { color: filter === value ? palette.ink : palette.muted }]}>{t[value]}</Text>
                </Pressable>
              ))}
            </View>
          </View>
          <SectionList sections={sections} keyExtractor={session => session.id} keyboardShouldPersistTaps="handled"
            stickySectionHeadersEnabled={false}
            contentContainerStyle={styles.list}
            ListEmptyComponent={
              <Text style={[styles.empty, { color: palette.muted }]}>{toolSessions.length ? t.noMatch : busy ? t.waitingForSessions : t.empty}</Text>
            }
            renderSectionHeader={({ section }) => section.title ? (
              <Text style={[
                styles.sectionHeader,
                section.key === 'sessions' && styles.sectionHeaderSpaced,
                { color: palette.muted },
              ]}>
                {section.title}
              </Text>
            ) : null}
            renderItem={({ item }) => (
              <Pressable accessibilityRole="button" onPress={() => router.push({ pathname: '/conversation/[id]', params: { id: item.id } })} style={({ pressed }) => [
                styles.row, { backgroundColor: palette.surface, borderColor: palette.border }, pressed && styles.dim,
              ]}>
                <View style={styles.rowTitleLine}>
                  {item.isPinned && !item.isArchived && <PinIcon color={palette.accent} />}
                  <Text numberOfLines={2} style={[styles.rowTitle, { color: palette.ink }]}>{item.title}</Text>
                </View>
                <Text style={[styles.meta, { color: palette.muted }]}>
                  {toolNames[item.tool]} · {new Date(item.updated).toLocaleDateString()}
                  {item.isArchived ? ' · ' + t.archived : ''}
                </Text>
              </Pressable>
            )}
          />
        </>
      ) : !busy && <Text style={[styles.empty, styles.list, { color: palette.muted, paddingTop: 8 }]}>{t.noSnapshot}</Text>}
    </SafeAreaView>
  );
}

const styles = StyleSheet.create({
  screen: { flex: 1 },
  header: { paddingHorizontal: 18, paddingTop: 16, gap: 3 },
  headerTitle: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: 10, minHeight: 44 },
  largeTitle: { fontSize: 32, lineHeight: 40, fontWeight: '700', letterSpacing: -0.7, flexShrink: 1 },
  title: { fontSize: 23, lineHeight: 30, fontWeight: '700' },
  headerActions: { flexDirection: 'row', alignItems: 'center', gap: 8 },
  iconButton: { width: 44, height: 44, borderWidth: StyleSheet.hairlineWidth, borderRadius: 22, alignItems: 'center', justifyContent: 'center' },
  connect: { alignItems: 'flex-start', marginTop: 12 },
  progressTrack: { height: 4, marginTop: 5, borderRadius: 2, overflow: 'hidden' },
  progressFill: { height: '100%' },
  action: { paddingHorizontal: 12, minHeight: 44, justifyContent: 'center', borderRadius: 9, borderWidth: StyleSheet.hairlineWidth },
  actionText: { fontSize: 14, fontWeight: '600' },
  dim: { opacity: 0.55 },
  controls: { paddingHorizontal: 18, paddingTop: 18, paddingBottom: 24, gap: 24 },
  search: { flexDirection: 'row', alignItems: 'center', gap: 8, borderWidth: StyleSheet.hairlineWidth, borderRadius: 13, paddingHorizontal: 12 },
  searchInput: { flex: 1, minHeight: 46, fontSize: 16, paddingVertical: 8 },
  segments: { flexDirection: 'row', borderRadius: 13, padding: 3 },
  filter: { flex: 1, minHeight: 44, alignItems: 'center', justifyContent: 'center', paddingHorizontal: 3, paddingVertical: 4,
    borderWidth: StyleSheet.hairlineWidth, borderColor: 'transparent', borderRadius: 10 },
  filterText: { fontSize: 13, fontWeight: '600', textAlign: 'center' },
  list: { paddingHorizontal: 18, paddingBottom: 20, gap: 8 },
  sectionHeader: { fontSize: 13, fontWeight: '700', paddingHorizontal: 2, paddingBottom: 2 },
  sectionHeaderSpaced: { paddingTop: 10 },
  row: { padding: 13, borderRadius: 9, borderWidth: StyleSheet.hairlineWidth, gap: 5 },
  rowTitleLine: { flexDirection: 'row', alignItems: 'flex-start', gap: 6 },
  pinIcon: { marginTop: 4 },
  rowTitle: { flex: 1, fontSize: 16, lineHeight: 22, fontWeight: '600' },
  meta: { fontSize: 13, lineHeight: 19 },
  empty: { paddingVertical: 18, fontSize: 16, lineHeight: 23 },
  bar: { paddingHorizontal: 18, paddingVertical: 8, borderBottomWidth: StyleSheet.hairlineWidth,
    flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: 8 },
  transcript: { padding: 16, gap: 10 },
  transcriptHeader: { gap: 6, paddingBottom: 7 },
  message: { padding: 13, borderRadius: 10, gap: 6 },
  messageRole: { fontSize: 13, fontWeight: '700' },
  messageText: { fontSize: 16, lineHeight: 23 },
  toolCalls: { textAlign: 'center', fontSize: 13, paddingVertical: 3 },
});
