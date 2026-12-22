import { onRequest } from 'firebase-functions/v2/https';
import { adaptFetchHandler } from './src/http_adapter.js';
import bdmCloudHandler from './src/bdm_cloud.js';
import comciganHandler from './src/comcigan.js';
import cloudAuthHandler from './src/cloud_auth.js';

const REGION = 'asia-northeast3';

export const bdmCloud = onRequest(
  { region: REGION, cors: false, memory: '256MiB', timeoutSeconds: 30 },
  adaptFetchHandler(bdmCloudHandler, () => process.env)
);

export const comcigan = onRequest(
  { region: REGION, cors: false, memory: '256MiB', timeoutSeconds: 30 },
  adaptFetchHandler(comciganHandler, () => process.env)
);

export const cloudAuth = onRequest(
  {
    region: REGION,
    cors: false,
    memory: '256MiB',
    timeoutSeconds: 30,
    secrets: ['GOOGLE_CLIENT_ID', 'GOOGLE_CLIENT_SECRET'],
  },
  adaptFetchHandler(cloudAuthHandler, () => process.env)
);
