import { Stack } from 'expo-router';
import { DarkTheme, DefaultTheme, ThemeProvider } from 'expo-router/react-navigation';
import { StatusBar } from 'expo-status-bar';

import { useReaderTheme } from '../Reader';
import { SessionProvider } from '../session-store';
import { UpdateNotice } from '../UpdateNotice';
import { strings as t } from '../strings';

export const unstable_settings = { anchor: '(tabs)' };

export default function RootLayout() {
  const { dark, palette } = useReaderTheme();
  const theme = dark ? DarkTheme : DefaultTheme;

  return (
    <ThemeProvider value={{ ...theme, colors: { ...theme.colors, background: palette.background } }}>
      <StatusBar style={dark ? 'light' : 'dark'} />
      <SessionProvider>
        <UpdateNotice />
        <Stack screenOptions={{ headerShown: false }}>
          <Stack.Screen name="(tabs)" />
          <Stack.Screen name="conversation/[id]" />
          <Stack.Screen name="settings" options={{
            headerShown: true,
            title: t.settings,
            headerStyle: { backgroundColor: palette.surface },
            headerTintColor: palette.ink,
          }} />
        </Stack>
      </SessionProvider>
    </ThemeProvider>
  );
}
