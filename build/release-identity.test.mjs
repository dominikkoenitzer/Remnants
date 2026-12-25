/*---------------------------------------------------------------------------------------------
 *  Copyright (c) Microsoft Corporation. All rights reserved.
 *  Licensed under the MIT License. See License.txt in the project root for license information.
 *--------------------------------------------------------------------------------------------*/

// The build identity check in release.yml: a clean app gives 0, an AI package in any place gives 1 and "is bundled".
//   node build/release-identity.test.mjs
import { spawnSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const repo = join(dirname(fileURLToPath(import.meta.url)), '..');
const require = createRequire(join(repo, 'package.json'));
// The same lookup as the step, which runs from the root of the repository.
const asar = require('./build/node_modules/@electron/asar');

const workflow = readFileSync(join(repo, '.github/workflows/release.yml'), 'utf8');
const step = workflow.slice(workflow.indexOf('- name: Verify the build identity'));
const match = /node -e '\n([\s\S]*?)\n\s*' "\$app"/.exec(step);
if (!match) {
	console.error('FAIL: no node -e script in the build identity step');
	process.exit(1);
}
const script = match[1];
const gone = '@anthropic-ai/sdk';

const tmp = mkdtempSync(join(tmpdir(), 'identity-'));
let failed = false;

// A clean app in a folder of its own, with spoil called on it to add one bad package; returns the app folder.
async function app(name, spoil) {
	const dir = join(tmp, name);
	const modules = join(dir, 'modules');
	const app = join(dir, 'app');
	mkdirSync(join(modules, 'lib'), { recursive: true });
	mkdirSync(app);
	writeFileSync(join(modules, 'lib', 'package.json'), '{"name":"lib"}');
	writeFileSync(join(app, 'product.json'), JSON.stringify({ extensionsGallery: { serviceUrl: 'https://open-vsx.org/vscode/gallery' }, enableTelemetry: false }));
	spoil?.(modules, app);
	await asar.createPackage(modules, join(app, 'node_modules.asar'));
	return app;
}
const plant = (folder) => {
	mkdirSync(join(folder, gone), { recursive: true });
	writeFileSync(join(folder, gone, 'package.json'), JSON.stringify({ name: gone }));
};

// Runs the step's script the way the step does, from the root of the repository.
function check(what, app, status, stderr) {
	const run = spawnSync(process.execPath, ['-e', script, app], { cwd: repo, encoding: 'utf8' });
	const err = run.stderr.trim();
	if (run.status === status && err === stderr) {
		console.log(`OK: ${what}`);
		return;
	}
	failed = true;
	console.error(`FAIL: ${what}\n  expected: exit ${status}, stderr ${JSON.stringify(stderr)}\n  got:      exit ${run.status}, stderr ${JSON.stringify(err)}`);
}

try {
	const bundled = `Identity check failed: ${gone} is bundled`;
	check('a clean app passes', await app('clean'), 0, '');
	check('a package inside node_modules.asar fails', await app('archive', (modules) => plant(modules)), 1, bundled);
	check('a package in node_modules beside the archive fails', await app('beside', (_, app) => plant(join(app, 'node_modules'))), 1, bundled);
	check('a package in node_modules.asar.unpacked fails', await app('unpacked', (_, app) => plant(join(app, 'node_modules.asar.unpacked'))), 1, bundled);
} finally {
	rmSync(tmp, { recursive: true, force: true });
}
process.exit(failed ? 1 : 0);
