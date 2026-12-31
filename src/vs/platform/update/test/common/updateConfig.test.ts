/*---------------------------------------------------------------------------------------------
 *  Copyright (c) Microsoft Corporation. All rights reserved.
 *  Licensed under the MIT License. See License.txt in the project root for license information.
 *--------------------------------------------------------------------------------------------*/

import assert from 'assert';
import { ensureNoDisposablesAreLeakedInTestSuite } from '../../../../base/test/common/utils.js';
import { Extensions, IConfigurationRegistry } from '../../../configuration/common/configurationRegistry.js';
import product from '../../../product/common/product.js';
import { Registry } from '../../../registry/common/platform.js';
import '../../common/update.config.contribution.js';

suite('Update settings', () => {
	ensureNoDisposablesAreLeakedInTestSuite();

	function properties() {
		return Registry.as<IConfigurationRegistry>(Extensions.Configuration).getConfigurationProperties();
	}

	test('update.mode keeps its values', () => {
		const mode = properties()['update.mode'];
		assert.deepStrictEqual(mode.enum, ['none', 'manual', 'start', 'default']);
		assert.strictEqual(mode.default, 'default');
	});

	test('update.mode promises no download, install or online service the build does not have', () => {
		const mode = properties()['update.mode'];
		const policy = mode.policy!.localization!;
		const texts = [mode.description!, ...mode.enumDescriptions!, policy.description.value, ...policy.enumDescriptions!.map(d => d.value)];
		for (const text of texts) {
			assert.doesNotMatch(text, /Microsoft|download|install|automatic updates|Updates will be available|Code will check/i, text);
		}
	});

	test('no background install switch without an update service', () => {
		if (!product.updateUrl) {
			assert.strictEqual(properties()['update.enableWindowsBackgroundUpdates'], undefined);
		}
	});

	test('release notes setting only when the build has release notes', () => {
		assert.strictEqual(!!properties()['update.showReleaseNotes'], !!product.releaseNotesUrl);
	});
});
