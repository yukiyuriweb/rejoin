import { InvalidDriveData, orderedSnapshot, parseIndex, parseSession, type CachedSession, type Snapshot } from './snapshot';
export { driveAccess } from './drive-access';

const filesURL = 'https://www.googleapis.com/drive/v3/files';
const indexName = 'rejoin-session-index-v2.json';

export class DriveError extends Error {
  constructor(readonly status: number) {
    super(`Google Drive HTTP ${status}`);
  }
}

export type SnapshotProgress =
  | { phase: 'checking' }
  | { phase: 'downloading'; total: number; completed: number; exportedAt: string; session?: CachedSession };

export async function fetchSnapshot(
  accessToken: string,
  previous: Snapshot | null,
  onProgress?: (progress: SnapshotProgress) => void,
): Promise<Snapshot | null> {
  const headers = { Authorization: `Bearer ${accessToken}` };
  const query = 'spaces=appDataFolder&pageSize=100'
    + '&q=' + encodeURIComponent(`trashed = false and name = '${indexName}'`)
    + '&fields=' + encodeURIComponent('nextPageToken,incompleteSearch,files(id)')
    + '&orderBy=' + encodeURIComponent('modifiedTime desc');

  async function request(url: string) {
    const abort = new AbortController();
    const deadline = setTimeout(() => abort.abort(), 60000);
    try {
      const response = await fetch(url, { headers, signal: abort.signal });
      if (!response.ok) throw new DriveError(response.status);
      return await response.text();
    } finally {
      clearTimeout(deadline);
    }
  }

  function download(fileId: string) {
    return request(`${filesURL}/${encodeURIComponent(fileId)}?alt=media`);
  }

  const cached = new Map(previous?.sessions.map(session => [session.id, session]));

  async function pull() {
    onProgress?.({ phase: 'checking' });
    let pageToken = '';
    do {
      const raw = await request(filesURL + '?' + query + pageToken);
      const page: { files: { id: string }[]; nextPageToken?: string; incompleteSearch?: boolean } = JSON.parse(raw);
      if (page.incompleteSearch) throw new InvalidDriveData('Incomplete Drive file listing');
      const file = page.files[0];
      if (file) {
        const index = parseIndex(await download(file.id));
        if (previous && !previous.partial && previous.exportedAt === index.exportedAt && cached.size === index.sessions.length
            && previous.sessions.every(session => cached.get(session.id) === session)
            && index.sessions.every(entry => cached.get(entry.id)?.fileId === entry.fileId)) {
          return previous;
        }
        const pending = index.sessions.filter(entry => cached.get(entry.id)?.fileId !== entry.fileId);
        const total = pending.length;
        let completed = 0;
        if (total > 0) onProgress?.({ phase: 'downloading', total, completed, exportedAt: index.exportedAt });
        const batchSize = 4;
        for (let offset = 0; offset < total; offset += batchSize) {
          const batch = pending.slice(offset, offset + batchSize);
          const results = await Promise.allSettled(batch.map(async entry => {
            const body = parseSession(await download(entry.fileId), entry.id);
            const session = { ...body, fileId: entry.fileId };
            cached.set(entry.id, session);
            onProgress?.({ phase: 'downloading', total, completed: ++completed, exportedAt: index.exportedAt, session });
          }));
          for (const result of results) {
            if (result.status === 'rejected') throw result.reason;
          }
        }
        return orderedSnapshot(index.exportedAt, index.sessions.map(entry => cached.get(entry.id)!));
      }
      pageToken = page.nextPageToken ? '&pageToken=' + encodeURIComponent(page.nextPageToken) : '';
    } while (pageToken);
    return null;
  }

  try {
    return await pull();
  } catch (error) {
    // The Mac may have published a new index and cleaned up bodies during this pull.
    if (error instanceof DriveError && error.status === 404) return pull();
    throw error;
  }
}
