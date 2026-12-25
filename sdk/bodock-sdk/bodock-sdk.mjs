/**
 * ESM entry point for bodock-sdk v2.0.0
 */
import { createRequire } from 'node:module';

let sdk;
if (typeof globalThis !== 'undefined' && globalThis.BodockSDK) {
  sdk = globalThis.BodockSDK;
} else if (typeof window !== 'undefined' && window.BodockSDK) {
  sdk = window.BodockSDK;
} else {
  const require = createRequire(import.meta.url);
  sdk = require('./bodock-sdk.js');
}

export const version = sdk.version;
export const school = sdk.school;
export const neis = sdk.neis;
export const timetable = sdk.timetable;
export const kv = sdk.kv;
export const toast = sdk.toast;
export const theme = sdk.theme;
export const storage = sdk.storage;
export const widget = sdk.widget;
export const ui = sdk.ui;
export const os = sdk.os;

export default sdk;
