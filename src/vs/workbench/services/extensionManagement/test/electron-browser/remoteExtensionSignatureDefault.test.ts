/*---------------------------------------------------------------------------------------------
 *  Copyright (c) Microsoft Corporation. All rights reserved.
 *  Licensed under the MIT License. See License.txt in the project root for license information.
 *--------------------------------------------------------------------------------------------*/
import assert from 'assert';
import { ensureNoDisposablesAreLeakedInTestSuite } from '../../../../../base/test/common/utils.js';
import { TestConfigurationService } from '../../../../../platform/configuration/test/common/testConfigurationService.js';
import { IGalleryExtension, ILocalExtension, InstallOptions, VerifyExtensionSignatureConfigKey } from '../../../../../platform/extensionManagement/common/extensionManagement.js';
import { NativeRemoteExtensionManagementService } from '../../electron-browser/remoteExtensionManagementService.js';

suite('Remote extension signature default', () => {

	ensureNoDisposablesAreLeakedInTestSuite();

	test('the remote is told to check only when the setting is on', async () => {
		const results: (boolean | undefined)[] = [];
		for (const setting of [undefined, false, true]) {
			const service = Object.create(NativeRemoteExtensionManagementService.prototype);
			Object.assign(service, {
				configurationService: new TestConfigurationService(setting === undefined ? {} : { [VerifyExtensionSignatureConfigKey]: setting }),
				doInstallFromGallery: async (_extension: IGalleryExtension, options: InstallOptions) => {
					results.push(options.donotVerifySignature);
					return {} as ILocalExtension;
				},
				installUIDependenciesAndPackedExtensions: async () => { },
			});
			await service.installFromGallery({} as IGalleryExtension);
		}
		assert.deepStrictEqual(results, [true, true, false]);
	});
});
