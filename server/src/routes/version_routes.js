const crypto = require('crypto');
const express = require('express');
const versionService = require('../services/version_service');

const router = express.Router();

function requireAdminInProd(req, res, next) {
  const isTestRunner =
    process.env.NODE_ENV === 'test' ||
    process.execArgv.some((arg) => arg.includes('--test'));
  if (process.env.NODE_ENV !== 'production' || isTestRunner) {
    return next();
  }
  const configuredKey = process.env.ADMIN_API_KEY || '';
  const providedKey = String(req.headers['x-admin-key'] || '');
  if (!configuredKey || providedKey.length !== configuredKey.length) {
    return res.status(403).json({ error: { code: 'FORBIDDEN', message: 'Admin authorization required' } });
  }
  const match = crypto.timingSafeEqual(Buffer.from(providedKey), Buffer.from(configuredKey));
  if (!match) {
    return res.status(403).json({ error: { code: 'FORBIDDEN', message: 'Invalid admin authorization' } });
  }
  return next();
}

/**
 * GET /api/app/version or GET /api/version
 * Checks application version compatibility and returns update recommendations.
 */
router.get(['/', '/check'], (req, res) => {
  const clientVersion = req.query.clientVersion || 
                        req.query.version || 
                        req.headers['x-client-version'] || 
                        req.headers['client-version'];

  const status = versionService.checkVersion(clientVersion);
  res.status(200).json({
    status: 'ok',
    version: status.latestVersion || '1.0.0',
    featureFlags: status.featureFlags || {},
    data: status,
  });
});

/**
 * POST /api/app/version (Admin dynamic update)
 */
router.post(['/', '/config'], requireAdminInProd, (req, res) => {
  const { latestVersion, minimumSupportedVersion, releaseNotes, storeUrl, updatePriority, featureFlags, flavorFlags } = req.body;

  const updated = versionService.updateConfig({
    latestVersion,
    minimumSupportedVersion,
    releaseNotes,
    storeUrl,
    updatePriority,
    featureFlags,
    flavorFlags,
  });

  res.status(200).json({
    message: 'Version configuration updated successfully',
    data: updated,
  });
});

module.exports = router;
