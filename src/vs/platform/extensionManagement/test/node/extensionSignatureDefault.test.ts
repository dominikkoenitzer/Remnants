/*---------------------------------------------------------------------------------------------
 *  Copyright (c) Microsoft Corporation. All rights reserved.
 *  Licensed under the MIT License. See License.txt in the project root for license information.
 *--------------------------------------------------------------------------------------------*/
import assert from 'assert';
import * as fs from 'fs';
import { tmpdir } from 'os';
import { CancellationToken } from '../../../../base/common/cancellation.js';
import { join } from '../../../../base/common/path.js';
import { URI } from '../../../../base/common/uri.js';
import { ensureNoDisposablesAreLeakedInTestSuite } from '../../../../base/test/common/utils.js';
import { getRandomTestPath } from '../../../../base/test/node/testUtils.js';
import { zip } from '../../../../base/node/zip.js';
import { TestConfigurationService } from '../../../configuration/test/common/testConfigurationService.js';
import { TargetPlatform } from '../../../extensions/common/extensions.js';
import { NullLogService } from '../../../log/common/log.js';
import { ExtensionSignatureVerificationCode, IGalleryExtension, ILocalExtension, InstallExtensionInfo, InstallExtensionResult, InstallOperation, InstallOptions, VerifyExtensionSignatureConfigKey } from '../../common/extensionManagement.js';
import { ExtensionKey } from '../../common/extensionManagementUtil.js';
import { ExtensionManagementService } from '../../node/extensionManagementService.js';

interface IInstallParts {
	download(extension: IGalleryExtension, operation: InstallOperation, donotVerifySignature: boolean | undefined): Promise<URI>;
	downloadAndExtractGalleryExtension(key: ExtensionKey, gallery: IGalleryExtension, operation: InstallOperation, options: object, token: CancellationToken): Promise<{ local: ILocalExtension }>;
	installGalleryExtensions(extensions: InstallExtensionInfo[]): Promise<InstallExtensionResult[]>;
}

// The service as it runs in a released build without @vscode/vsce-sign: the check
// of a signed extension answers nothing.
suite('Extension signature default', () => {

	ensureNoDisposablesAreLeakedInTestSuite();

	const location = URI.file('/made-up/extension.vsix');
	const signed = { identifier: { id: 'pub.a' }, version: '1.0.0', isSigned: true } as IGalleryExtension;
	const unsigned = { ...signed, isSigned: false } as IGalleryExtension;

	function aService(setting: boolean | undefined, vsix = location) {
		const asked: boolean[] = [];
		const service = Object.create(ExtensionManagementService.prototype);
		Object.assign(service, {
			configurationService: new TestConfigurationService(setting === undefined ? {} : { [VerifyExtensionSignatureConfigKey]: setting }),
			environmentService: { isBuilt: true },
			extensionGalleryManifestService: { getExtensionGalleryManifest: async () => null },
			logService: new NullLogService(),
			_targetPlatformPromise: Promise.resolve(TargetPlatform.LINUX_X64),
			extensionsScanner: { extractUserExtension: async () => ({ identifier: { id: 'pub.a' } }) },
			extensionsDownloader: {
				delete: async () => { },
				download: async (extension: IGalleryExtension, _operation: InstallOperation, verify: boolean) => {
					asked.push(verify);
					return { location: vsix, verificationStatus: verify && !extension.isSigned ? ExtensionSignatureVerificationCode.NotSigned : undefined };
				}
			}
		});
		return { service: service as IInstallParts, asked };
	}

	async function aPackage(folder: string, name: string): Promise<URI> {
		const vsix = join(folder, `${name}.vsix`);
		await zip(vsix, [{ path: 'extension/package.json', contents: JSON.stringify({ name, publisher: 'pub', version: '1.0.0', engines: { vscode: '*' } }) }]);
		return URI.file(vsix);
	}

	for (const operation of [InstallOperation.Install, InstallOperation.Update]) {
		test(`a signed extension comes through without a setting (operation ${operation})`, async () => {
			const { service, asked } = aService(undefined);
			assert.strictEqual((await service.download(signed, operation, undefined)).toString(), location.toString());
			assert.deepStrictEqual(asked, [false]);
		});
	}

	test('a signed extension comes through with the setting off', async () => {
		const { service } = aService(false);
		assert.strictEqual((await service.download(signed, InstallOperation.Install, undefined)).toString(), location.toString());
	});

	test('a signed extension is refused with the setting on', async () => {
		const { service } = aService(true);
		await assert.rejects(service.download(signed, InstallOperation.Install, undefined), /Signature verification was not executed/);
	});

	test('an unsigned extension comes through with and without the setting', async () => {
		for (const setting of [undefined, true, false]) {
			const { service } = aService(setting);
			assert.strictEqual((await service.download(unsigned, InstallOperation.Install, undefined)).toString(), location.toString());
		}
	});

	// What a remote sees: no setting of its own, only the choice that was sent along.
	for (const { choice, refused } of [{ choice: false, refused: true }, { choice: true, refused: false }, { choice: undefined, refused: false }]) {
		test(`a remote without the setting obeys the choice sent along (${choice})`, async () => {
			const folder = getRandomTestPath(tmpdir(), 'vsctests', 'signatureDefault');
			fs.mkdirSync(folder, { recursive: true });
			const { service, asked } = aService(undefined, await aPackage(folder, 'a'));
			const installed: string[] = [];
			Object.assign(service, {
				galleryService: { isEnabled: () => true },
				productService: {},
				checkAndGetCompatibleVersion: async (extension: IGalleryExtension) => ({ extension, manifest: {} }),
				installExtensions: async (extensions: { extension: IGalleryExtension; options: InstallOptions }[]) => {
					for (const { extension, options } of extensions) {
						await service.downloadAndExtractGalleryExtension(new ExtensionKey(extension.identifier, extension.version), extension, InstallOperation.Install, options, CancellationToken.None);
						installed.push(extension.identifier.id);
					}
					return [];
				},
			});
			const options: InstallOptions = choice === undefined ? {} : { donotVerifySignature: choice };
			const install = service.installGalleryExtensions([{ extension: signed, options }]);
			try {
				if (refused) {
					await assert.rejects(install, /Signature verification was not executed/);
				} else {
					await install;
				}
			} finally {
				await fs.promises.rm(folder, { recursive: true, force: true });
			}
			assert.deepStrictEqual({ asked, installed }, { asked: [refused], installed: refused ? [] : ['pub.a'] });
		});
	}

	test('a package with another name inside stays refused', async () => {
		const folder = getRandomTestPath(tmpdir(), 'vsctests', 'signatureDefault');
		fs.mkdirSync(folder, { recursive: true });
		try {
			const install = async (name: string) => {
				const { service } = aService(undefined, await aPackage(folder, name));
				return service.downloadAndExtractGalleryExtension(new ExtensionKey(signed.identifier, signed.version), signed, InstallOperation.Install, {}, CancellationToken.None);
			};
			assert.strictEqual((await install('a')).local.identifier.id, 'pub.a');
			await assert.rejects(install('b'), /manifest mismatch/);
		} finally {
			await fs.promises.rm(folder, { recursive: true, force: true });
		}
	});
});
