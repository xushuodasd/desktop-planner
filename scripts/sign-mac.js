'use strict';

const { signApp } = require('@electron/osx-sign');

module.exports = async function signMac(options) {
  if (options.identity) {
    await signApp(options);
    return;
  }
  if (process.env.CSC_LINK || process.env.CSC_NAME) {
    throw new Error('No valid macOS application signing identity was found.');
  }

  // Re-seal the repackaged Electron bundle for local installation without a Developer ID.
  console.log('[sign-mac] Using an ad hoc signature for local testing.');
  await signApp({
    ...options,
    identity: '-',
    preAutoEntitlements: false,
    optionsForFile: (file) => ({
      ...options.optionsForFile(file),
      hardenedRuntime: false,
      timestamp: 'none',
    }),
  });
};
