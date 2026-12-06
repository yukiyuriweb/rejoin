import type { DriveAccess } from './drive-access';
import { toolNames, type Snapshot } from './snapshot';

const topics = [
  '検索結果の表示を見直す', '週次レポートの下書き', '設定画面のラベルを確認する',
  '画像の読み込みを確認する', 'メモの整理', '日付表示のテスト',
  '資料の目次を更新する', 'リリースノートの下書き', 'モバイル表示の確認',
  'キーボード操作の確認', 'リンク切れの確認', '配色の調整',
];
const tools = Object.keys(toolNames) as (keyof typeof toolNames)[];
const time = Date.UTC(2026, 10, 29, 0);
const sample: Snapshot = {
  version: 2,
  exportedAt: new Date(time).toISOString(),
  sessions: topics.map((title, index) => ({
    id: `example-${index}`,
    fileId: `example-file-${index}`,
    title,
    tool: tools[index % tools.length],
    updated: new Date(time - index * 86400000).toISOString(),
    isArchived: index % 3 === 2,
    isPinned: index === 0 || index === 4,
    messages: [
      { role: 'user', text: `「${title}」の作業を進めてください。` },
      { role: 'assistant', text: 'これは Web プレビュー用のサンプル会話です。' },
    ],
  })),
};

export const driveAccess: DriveAccess = {
  async readSnapshot() { return JSON.stringify(sample); },
  async saveSnapshot() {},
  async clearSnapshot() {},
};
