/*---------------------------------------------------------------------------------------------
 *  Copyright (c) Microsoft Corporation. All rights reserved.
 *  Licensed under the MIT License. See License.txt in the project root for license information.
 *--------------------------------------------------------------------------------------------*/

// What the README promises, read from the sources, so an update from upstream cannot undo it unseen.
// Needs no packages:
//   node build/remnants-promises.test.mjs [folder]
import { readFileSync, readdirSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const repo = resolve(process.argv[2] ?? join(dirname(fileURLToPath(import.meta.url)), '..'));
const read = path => readFileSync(join(repo, path), 'utf8');
const block = (text, start, end) => {
	const from = text.indexOf(start);
	return from < 0 ? '' : text.slice(from, text.indexOf(end, from));
};

let failed = 0;
function check(name, problem) {
	console.log(`${problem ? 'FAIL' : 'ok'}: ${name}${problem ? `: ${problem}` : ''}`);
	failed += problem ? 1 : 0;
}

function sources(folder) {
	return readdirSync(join(repo, folder), { withFileTypes: true, recursive: true })
		.filter(entry => entry.isFile() && /\.(ts|js|html)$/.test(entry.name))
		.map(entry => join(entry.parentPath, entry.name));
}

const found = sources('src').filter(path => /vscode-probot|duplicate_candidates/.test(readFileSync(path, 'utf8')));
check('no report form knows the server that took typed text', found.join(', '));

const form = 'src/vs/workbench/contrib/issue/browser/';
const calls = [read(`${form}baseIssueReporterService.ts`), read(`${form}issueReporterOverlay.ts`)].map(text => text.match(/\bfetch\(/g)?.length ?? 0);
// The classic form also sends the finished report when the person is signed in to GitHub.
check('the two report forms hold no fetch besides the search button and the submit', calls.join() === '2,1' ? '' : `found ${calls.join(' and ')}`);

const signature = block(read('src/vs/workbench/contrib/extensions/browser/extensions.contribution.ts'), '[VerifyExtensionSignatureConfigKey]: {', '},');
const checker = '@vscode/vsce-sign' in JSON.parse(read('package.json')).dependencies;
check('signatures are asked for only when the checker ships', signature.includes(`default: ${checker}`) ? '' : `checker ships: ${checker}, setting: ${/default: \w+/.exec(signature)?.[0]}`);
check('the same where the setting is not registered', read('src/vs/platform/extensionManagement/node/extensionManagementService.ts').includes(`isBoolean(value) ? value : ${checker};`) ? '' : 'extensionManagementService.ts says otherwise');

check('a choice about the signature that came along is kept apart from none', read('src/vs/platform/extensionManagement/node/extensionManagementService.ts').includes('!options.donotVerifySignature') ? 'extensionManagementService.ts takes both for the same' : '');

const telemetry = block(read('src/vs/platform/telemetry/common/telemetryService.ts'), '[TELEMETRY_SETTING_ID]: {', `'policy'`);
check('the telemetry setting is off by default', telemetry.includes(`'default': TelemetryConfiguration.OFF`) ? '' : /'default': [\w.]+/.exec(telemetry)?.[0] ?? 'no default');
check('no choice says that the product sends data', /"Sends /.exec(telemetry)?.[0]);

for (const [name, folder] of [['the GitHub sign-in', 'github-authentication'], ['the TypeScript extension', 'typescript-language-features']]) {
	const extension = join('extensions', folder);
	const clients = [...sources(join(extension, 'src')), join(repo, extension, 'package.json'), join(repo, extension, 'package-lock.json')].filter(path => /tas-client/.test(readFileSync(path, 'utf8')));
	check(`${name} has no experiment client`, clients.join(', '));
}

const shown = read('build/win32/code.iss').split('\n').filter(line => /MsgBox\(|^\s*Description:|SuppressibleMsgBox/.test(line) && !line.trim().startsWith('//'));
check('the Windows installer shows no other product', shown.filter(line => /VS Code|visualstudio\.com/.test(line)).join(' ').trim());

const uninstall = read('resources/linux/tarball/uninstall.sh');
const places = [block(uninstall, '# Your settings', 'set -euo'), uninstall.slice(uninstall.lastIndexOf('echo '))];
check('the Linux uninstall names both folders, at its top and at its end', places.every(text => text.includes('~/.config/@@NAME_SHORT@@') && /~\/\.(@@APPNAME@@|\$APP)/.test(text)) ? '' : 'a folder is missing');

// Git asks for the GitHub sign-in while github.gitAuthentication is on, and every account provider in the build ships.
const gitSignIn = block(read('extensions/github/package.json'), '"github.gitAuthentication"', '}').includes('"default": true');
const providers = [...read('build/npm/dirs.ts').matchAll(/'extensions\/(\w+)-authentication'/g)].map(([, name]) => ({ github: 'GitHub', microsoft: 'Microsoft' })[name] ?? name);
const told = ['site/page.json', 'site/index.html', 'site/llms.txt', 'build/release-notes.sh'];
check('no text says nothing signs in while Git can ask for the GitHub sign-in', told.filter(path => gitSignIn && (/no sign-in|nothing asks you to sign in|signs in/i.test(read(path)) || !read(path).includes('sign in to GitHub'))).join(', '));
check('the texts name every sign-in that ships', told.filter(path => !read(path).includes(`${new Intl.ListFormat('en').format(providers)} sign-ins`)).join(', '));
check('no contributor text says the account integrations are gone while their providers ship', ['CONTRIBUTING.md', '.github/pull_request_template.md'].filter(path => providers.length && /account integrations/.test(read(path))).join(', '));

// The release workflow starts only the installers it resolves by name, mounts the disk images without starting them, and never runs makepkg.
const release = read('.github/workflows/release.yml').split('\n');
const unrun = [
	['the machine-wide installers', /machine-wide|system installers/, !release.some(line => /RemnantsSetup-/.test(line) && /Resolve-Path|Start-Process|VERYSILENT/.test(line))],
	['the PKGBUILD', /PKGBUILD/, !release.some(line => /\bmakepkg\b/.test(line))],
	['the disk images', /disk images/, !/--version|\bopen\b/.test(read('build/darwin/package-dmg.sh')), 'mounted'],
].filter(([, , never]) => never);
const proof = /[^.]*install(?:ed|s) and run[^.]*\./.exec(read('CHANGES.md').replace(/\s+/g, ' '))?.[0] ?? '';
check('CHANGES.md names the assets the release workflow never runs', [...unrun.filter(([, named]) => !named.test(proof)).map(([name]) => name), ...(unrun.length && /Every asset is installed/.test(proof) ? ['says every asset'] : [])].join(', '));
const never = /[^.]*only assets never installed\./.exec(read('RELEASING.md').replace(/\s+/g, ' '))?.[0] ?? '';
check('RELEASING.md names the same assets as never installed', unrun.filter(([, named, , mounted]) => !mounted && !named.test(never)).map(([name]) => name).join(', '));

// CI runs more than the type check, so the contributor texts point to the workflow for the rest.
const gates = read('.github/workflows/ci.yml').split('\n').filter(line => /^\s+(- )?run: /.test(line) && !/typecheck-client/.test(line)).length;
check('the contributor texts call the type check one of several CI gates', gates ? ['CONTRIBUTING.md', '.github/pull_request_template.md'].filter(path => /same gate CI runs/.test(read(path)) || !read(path).includes('.github/workflows/ci.yml')).join(', ') : '');

process.exit(failed ? 1 : 0);
