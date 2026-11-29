import { Tabs } from 'expo-router';
import { PlatformPressable } from 'expo-router/react-navigation';
import { Image, Platform } from 'react-native';

import { useReaderTheme } from '../../Reader';
import { toolTitles } from '../../snapshot';

const tabs = [
  { name: 'index', title: toolTitles.claude, icon: require('../../assets/tab-icons/claudecode-color.png') },
  { name: 'codex', title: toolTitles.codex, icon: require('../../assets/tab-icons/codex-color.png') },
  { name: 'gemini', title: toolTitles.antigravity, icon: require('../../assets/tab-icons/gemini-color.png') },
  { name: 'copilot', title: toolTitles.copilot, icon: require('../../assets/tab-icons/githubcopilot.png') },
] as const;
const codexDarkIcon = require('../../assets/tab-icons/codex-transparent.png');

export default function TabLayout() {
  const { dark, palette } = useReaderTheme();

  return (
    <Tabs backBehavior="history" screenOptions={{
      headerShown: false,
      tabBarPosition: 'bottom',
      tabBarLabelPosition: 'below-icon',
      tabBarHideOnKeyboard: true,
      tabBarActiveTintColor: palette.accent,
      tabBarInactiveTintColor: palette.muted,
      tabBarButton: Platform.OS === 'android' ? props => (
        <PlatformPressable {...props} android_ripple={{
          radius: 20,
          color: dark ? 'rgba(255, 255, 255, 0.08)' : 'rgba(0, 0, 0, 0.06)',
          borderless: false,
        }} />
      ) : undefined,
      tabBarStyle: { backgroundColor: palette.surface, borderTopColor: palette.border },
    }}>
      {tabs.map(({ name, title, icon }) => (
        <Tabs.Screen key={name} name={name} options={{
          title,
          tabBarAccessibilityLabel: title,
          tabBarIcon: ({ focused, size }) => (
            <Image accessible={false} source={dark && name === 'codex' ? codexDarkIcon : icon} resizeMode="contain" style={{
              width: size,
              height: size,
              opacity: focused ? 1 : 0.8,
              tintColor: name === 'copilot' ? palette.ink : undefined,
            }} />
          ),
        }} />
      ))}
    </Tabs>
  );
}
