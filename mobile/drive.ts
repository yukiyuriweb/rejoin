import { maximumSnapshotBytes } from './snapshot';
export { driveAccess } from './drive-access';

const filesURL = 'https://www.googleapis.com/drive/v3/files';

export class DriveError extends Error {
  constructor(readonly status: number) {
    super(`Google Drive HTTP ${status}`);
  }
}

export async function fetchSnapshot(accessToken: string): Promise<string | null> {
  const abort = new AbortController();
  const deadline = setTimeout(() => abort.abort(), 30000);
  const headers = { Authorization: `Bearer ${accessToken}` };
  const query = 'spaces=appDataFolder&pageSize=100'
    + '&q=' + encodeURIComponent("name = 'rejoin-sessions.json'")
    + '&fields=' + encodeURIComponent('nextPageToken,files(id,size)')
    + '&orderBy=' + encodeURIComponent('modifiedTime desc');

  async function request(url: string) {
    const response = await fetch(url, { headers, signal: abort.signal });
    if (!response.ok) throw new DriveError(response.status);
    return response;
  }

  try {
    let pageToken = '';
    do {
      const response = await request(filesURL + '?' + query + pageToken);
      const page: { files?: { id: string; size?: string }[]; nextPageToken?: string } = await response.json();
      const file = page.files?.[0];
      if (file) {
        if (Number(file.size) > maximumSnapshotBytes) throw new DriveError(413);
        const fileResponse = await request(`${filesURL}/${encodeURIComponent(file.id)}?alt=media`);
        if (Number(fileResponse.headers.get('content-length')) > maximumSnapshotBytes) {
          throw new DriveError(413);
        }
        return await fileResponse.text();
      }
      pageToken = page.nextPageToken ? '&pageToken=' + encodeURIComponent(page.nextPageToken) : '';
    } while (pageToken);
    return null;
  } finally {
    clearTimeout(deadline);
  }
}
