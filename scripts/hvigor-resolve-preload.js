'use strict';
const Module = require('module');
const path = require('path');

const origResolve = Module._resolveFilename;
const hvigorToolsDir = process.env.DEVECO_HVIGOR_TOOLS || 'D:/harmony/DevEcoStudio/tools/hvigor';
const MAP = [
  ['@ohos/hvigor-ohos-plugin', path.join(hvigorToolsDir, 'hvigor-ohos-plugin')],
  ['@ohos/hvigor', path.join(hvigorToolsDir, 'hvigor')],
];

Module._resolveFilename = function (request, parent, isMain, options) {
  for (let i = 0; i < MAP.length; i++) {
    const prefix = MAP[i][0];
    const target = MAP[i][1];
    if (request === prefix || request.startsWith(prefix + '/')) {
      const mapped = target + request.slice(prefix.length);
      return origResolve.call(this, mapped, parent, isMain, options);
    }
  }
  return origResolve.call(this, request, parent, isMain, options);
};
