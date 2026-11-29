import { Stack } from 'expo-router';
import { DarkTheme, DefaultTheme, ThemeProvider } from 'expo-router/react-navigation';
import { StatusBar } from 'expo-status-bar';

import { useReaderTheme } from '../Reader';
import { SessionProvider } from '../session-store';

export const unstable_settings = { anchor: '(tabs)' };

export default function RootLayout() {
  const { dark, palette } = useReaderTheme();
  const theme = dark ? DarkTheme : DefaultTheme;

  return (
    <ThemeProvider value={{ ...theme, colors: { ...theme.colors, background: palette.background } }}>
      <StatusBar style={dark ? 'light' : 'dark'} />
      <SessionProvider>
        <Stack screenOptions={{ headerShown: false }}>
          <Stack.Screen name="(tabs)" />
          <Stack.Screen name="conversation/[id]" />
        </Stack>
      </SessionProvider>
    </ThemeProvider>
  );
}
