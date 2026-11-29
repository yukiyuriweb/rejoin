export const maximumSnapshotBytes = 16 * 1024 * 1024;

export const toolNames = {
  codex: 'Codex',
  claude: 'Claude Code',
  antigravity: 'Antigravity CLI',
  copilot: 'GitHub Copilot CLI',
};

export const toolTitles: Record<keyof typeof toolNames, string> = {
  claude: 'Claude Code',
  codex: 'Codex',
  antigravity: 'Gemini',
  copilot: 'Copilot',
};

export type Message =
  | { role: 'user' | 'assistant'; text: string }
  | { role: 'tools'; count: number };

export type Session = {
  id: string;
  tool: keyof typeof toolNames;
  title: string;
  updated: string;
  isArchived: boolean;
  transcriptUnavailable?: boolean;
  messages: Message[];
};

export type Snapshot = { version: 1; exportedAt: string; sessions: Session[] };

function isObject(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function isDate(value: unknown): value is string {
  return typeof value === 'string' && Number.isFinite(Date.parse(value));
}

function isMessage(value: unknown): value is Message {
  if (!isObject(value)) return false;
  if (value.role === 'tools') {
    return typeof value.count === 'number' && Number.isSafeInteger(value.count) && value.count > 0;
  }
  return (value.role === 'user' || value.role === 'assistant') && typeof value.text === 'string';
}

function isSession(value: unknown): value is Session {
  return isObject(value)
    && typeof value.id === 'string' && value.id.length > 0
    && typeof value.tool === 'string' && Object.hasOwn(toolNames, value.tool)
    && typeof value.title === 'string'
    && isDate(value.updated)
    && typeof value.isArchived === 'boolean'
    && (value.transcriptUnavailable === undefined || typeof value.transcriptUnavailable === 'boolean')
    && Array.isArray(value.messages) && value.messages.every(isMessage);
}

export function parseSnapshot(raw: string): Snapshot {
  if (raw.length > maximumSnapshotBytes) throw new Error('Snapshot too large');
  const value: unknown = JSON.parse(raw);
  if (!isObject(value) || value.version !== 1 || !isDate(value.exportedAt)
      || !Array.isArray(value.sessions) || !value.sessions.every(isSession)) {
    throw new Error('Unsupported snapshot');
  }

  const sessions = value.sessions;
  if (new Set(sessions.map(session => session.id)).size !== sessions.length) {
    throw new Error('Duplicate sessions');
  }
  return {
    version: value.version,
    exportedAt: value.exportedAt,
    sessions: sessions.sort((a, b) => Date.parse(b.updated) - Date.parse(a.updated)),
  };
}
