import { requireNativeModule } from 'expo';

export interface DriveAccess {
  authorize?: (interactive: boolean) => Promise<string | null>;
  readSnapshot(): Promise<string | null>;
  saveSnapshot(raw: string): Promise<void>;
  clearSnapshot(): Promise<void>;
}

export const driveAccess = requireNativeModule<DriveAccess>('RejoinDriveAccess');
