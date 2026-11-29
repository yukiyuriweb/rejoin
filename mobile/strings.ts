const japanese = Intl.DateTimeFormat().resolvedOptions().locale.toLowerCase().startsWith('ja');

const en = {
  back: 'Sessions', search: 'Search sessions and conversations', more: 'More actions',
  all: 'All', active: 'Active', archived: 'Archived', refresh: 'Refresh',
  connect: 'Connect Google Drive', clear: 'Clear local copy', clearTitle: 'Clear the local copy?',
  clearBody: 'The Drive snapshot stays available. Connect again to download it to this device.',
  cancel: 'Cancel', noMatch: 'No matching sessions', empty: 'No sessions for this tool',
  noSnapshot: 'Upload a snapshot from Mobile Sharing on the Mac. Connect with the same Google account.',
  missing: 'No snapshot was found in Google Drive.',
  reconnect: 'Tap Refresh and allow Rejoin to access Google Drive again.',
  accessDenied: 'Google denied access. Check that this account created the Personal mode project.',
  oversized: 'The Drive snapshot exceeds the 16 MB size limit.',
  invalid: 'Could not read the Drive snapshot. Try uploading a fresh copy from the Mac.',
  offline: 'Could not refresh from Google Drive. Check your connection and try again.',
  localError: 'Could not access saved sessions on this device.',
  transcriptUnavailable: 'The conversation could not be read on the Mac.',
  sessionMissing: 'This session is unavailable on this device.',
  preview: 'Sample',
  user: 'You', assistant: 'Agent',
  tools: (count: number) => `${count} tool ${count === 1 ? 'call' : 'calls'}`,
  updated: (time: string) => `Exported from Mac ${time}`,
};

const ja: typeof en = {
  back: 'セッション一覧', search: 'タイトル・会話を検索', more: 'その他の操作',
  all: 'すべて', active: '未アーカイブ', archived: 'アーカイブ済み', refresh: '更新',
  connect: 'Google Driveに接続', clear: '端末の履歴を消去', clearTitle: '端末の履歴を消去しますか？',
  clearBody: 'Drive上の履歴は保持されます。再接続するとこの端末に取り込めます。',
  cancel: 'キャンセル', noMatch: '一致するセッションがありません', empty: 'このツールのセッションはありません',
  noSnapshot: 'Macの「スマホで閲覧」から書き出し、同じGoogleアカウントで接続してください。',
  missing: 'Google Driveにスナップショットが見つかりません。',
  reconnect: '「更新」を押し、Google Driveへのアクセスを再度許可してください。',
  accessDenied: 'Googleがアクセスを拒否しました。Personal modeを作成したアカウントで接続してください。',
  oversized: 'スナップショットが上限の16 MBを超えています。',
  invalid: 'スナップショットを読み取れませんでした。Macから書き出し直してください。',
  offline: 'Google Driveから更新できませんでした。接続を確認して再試行してください。',
  localError: '端末に保存したセッションを読み書きできませんでした。',
  transcriptUnavailable: 'Macで会話本文を読み込めませんでした。',
  sessionMissing: 'この端末にセッションが見つかりません。',
  preview: 'サンプル',
  user: 'あなた', assistant: 'エージェント',
  tools: count => `ツール呼び出し ${count}件`,
  updated: time => `Macで書き出し ${time}`,
};

export const strings = japanese ? ja : en;
