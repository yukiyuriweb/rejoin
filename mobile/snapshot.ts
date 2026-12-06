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
  isPinned?: boolean;
  transcriptUnavailable?: boolean;
  messages: Message[];
};

export type CachedSession = Session & { fileId: string };
export type Snapshot = { version: 2; exportedAt: string; sessions: CachedSession[]; partial?: true };
export type DriveIndex = { exportedAt: string; sessions: { id: string; fileId: string }[] };

export class InvalidDriveData extends Error {}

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
    && (value.isPinned === undefined || typeof value.isPinned === 'boolean')
    && (value.transcriptUnavailable === undefined || typeof value.transcriptUnavailable === 'boolean')
    && Array.isArray(value.messages) && value.messages.every(isMessage);
}

function parseJSON(raw: string): unknown {
  try {
    return JSON.parse(raw);
  } catch {
    throw new InvalidDriveData('Invalid JSON');
  }
}

function validIndexEntry(value: unknown): value is { id: string; fileId: string } {
  return isObject(value)
    && typeof value.id === 'string' && value.id.length > 0
    && typeof value.fileId === 'string' && value.fileId.length > 0;
}

function hasUniqueEntries(entries: { id: string; fileId: string }[]): boolean {
  return new Set(entries.map(entry => entry.id)).size === entries.length
    && new Set(entries.map(entry => entry.fileId)).size === entries.length;
}

export function parseIndex(raw: string): DriveIndex {
  const value = parseJSON(raw);
  if (!isObject(value) || value.version !== 2 || !isDate(value.exportedAt)
      || !Array.isArray(value.sessions) || !value.sessions.every(validIndexEntry)
      || !hasUniqueEntries(value.sessions)) {
    throw new InvalidDriveData('Invalid Drive index');
  }
  return { exportedAt: value.exportedAt, sessions: value.sessions };
}

export function parseSession(raw: string, id: string): Session {
  const value = parseJSON(raw);
  if (!isSession(value) || value.id !== id) throw new InvalidDriveData('Invalid Drive session');
  return value;
}

export function parseSnapshot(raw: string): Snapshot | null {
  const value = parseJSON(raw);
  if (isObject(value) && value.version === 1) return null;
  if (!isObject(value) || value.version !== 2 || !isDate(value.exportedAt)
      || (value.partial !== undefined && value.partial !== true)
      || !Array.isArray(value.sessions) || !value.sessions.every(
        (entry): entry is CachedSession => isSession(entry) && validIndexEntry(entry),
      ) || !hasUniqueEntries(value.sessions)) {
    throw new InvalidDriveData('Invalid local cache');
  }
  return orderedSnapshot(value.exportedAt, value.sessions, value.partial);
}

export function orderedSnapshot(exportedAt: string, sessions: CachedSession[], partial?: true): Snapshot {
  return {
    version: 2,
    exportedAt,
    ...(partial ? { partial } : {}),
    sessions: sessions.sort((a, b) => Date.parse(b.updated) - Date.parse(a.updated)),
  };
}
