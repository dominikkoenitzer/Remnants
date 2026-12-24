// The build identity check in release.yml must fail on an AI package packed into node_modules.asar.
//   node build/release-identity.test.mjs
import { spawnSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const repo = join(dirname(fileURLToPath(import.meta.url)), '..');
const require = createRequire(join(repo, 'build', 'package.json'));
const asar = require('@electron/asar');

const workflow = readFileSync(join(repo, '.github/workflows/release.yml'), 'utf8');
const step = workflow.slice(workflow.indexOf('- name: Verify the build identity'));
const match = /node -e '\n([\s\S]*?)\n\s*' "\$app"/.exec(step);
if (!match) {
	console.error('FAIL: no node -e script in the build identity step');
	process.exit(1);
}
const script = match[1];

const tmp = mkdtempSync(join(tmpdir(), 'identity-'));
try {
	const app = join(tmp, 'app');
	const modules = join(tmp, 'modules');
	mkdirSync(app);
	mkdirSync(join(modules, '@anthropic-ai', 'sdk'), { recursive: true });
	writeFileSync(join(modules, '@anthropic-ai', 'sdk', 'package.json'), '{"name":"@anthropic-ai/sdk"}');
	writeFileSync(join(app, 'product.json'), JSON.stringify({ extensionsGallery: { serviceUrl: 'https://open-vsx.org/vscode/gallery' }, enableTelemetry: false }));
	await asar.createPackage(modules, join(app, 'node_modules.asar'));

	const check = () => spawnSync(process.execPath, ['-e', script, app], { cwd: repo, encoding: 'utf8' });
	const packed = check();
	if (packed.status === 0 || !packed.stderr.includes('@anthropic-ai/sdk is bundled')) {
		console.error(`FAIL: the check did not name @anthropic-ai/sdk inside node_modules.asar: ${packed.stderr}`);
		process.exit(1);
	}
	console.log('OK: a packed AI package fails the build identity check');

	// Without one it passes, so a check that cannot run at all does not look like one that works.
	const clean = join(tmp, 'clean');
	mkdirSync(join(clean, 'other'), { recursive: true });
	writeFileSync(join(clean, 'other', 'package.json'), '{"name":"other"}');
	await asar.createPackage(clean, join(app, 'node_modules.asar'));
	const passed = check();
	if (passed.status !== 0) {
		console.error(`FAIL: the check stopped a build without an AI package: ${passed.stderr}`);
		process.exit(1);
	}
	console.log('OK: a build without one passes');
} finally {
	rmSync(tmp, { recursive: true, force: true });
}
