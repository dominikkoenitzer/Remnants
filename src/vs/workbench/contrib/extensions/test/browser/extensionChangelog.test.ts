/*---------------------------------------------------------------------------------------------
 *  Copyright (c) Microsoft Corporation. All rights reserved.
 *  Licensed under the MIT License. See License.txt in the project root for license information.
 *--------------------------------------------------------------------------------------------*/

import assert from 'assert';
import { CancellationToken } from '../../../../../base/common/cancellation.js';
import { mock } from '../../../../../base/test/common/mock.js';
import { ensureNoDisposablesAreLeakedInTestSuite } from '../../../../../base/test/common/utils.js';
import { IExtensionGalleryService, ILocalExtension } from '../../../../../platform/extensionManagement/common/extensionManagement.js';
import { ExtensionType } from '../../../../../platform/extensions/common/extensions.js';
import { IFileService } from '../../../../../platform/files/common/files.js';
import { ILogService } from '../../../../../platform/log/common/log.js';
import { IProductService } from '../../../../../platform/product/common/productService.js';
import { ITelemetryService } from '../../../../../platform/telemetry/common/telemetry.js';
import { Extension } from '../../browser/extensionsWorkbenchService.js';
import { ExtensionState } from '../../common/extensions.js';

suite('Extension changelog of a built-in extension', () => {
	ensureNoDisposablesAreLeakedInTestSuite();

	function builtin(releaseNotesUrl: string | undefined): Extension {
		const local = new class extends mock<ILocalExtension>() {
			override readonly type = ExtensionType.System;
			override readonly isBuiltin = true;
		};
		const productService = new class extends mock<IProductService>() {
			override readonly releaseNotesUrl = releaseNotesUrl;
		};
		return new Extension(
			() => ExtensionState.Installed,
			() => undefined,
			undefined,
			local,
			undefined,
			undefined,
			new class extends mock<IExtensionGalleryService>() { },
			new class extends mock<ITelemetryService>() { },
			new class extends mock<ILogService>() { },
			new class extends mock<IFileService>() { },
			productService
		);
	}

	test('has no changelog tab and no link to release notes the build does not have', async () => {
		const extension = builtin(undefined);
		assert.strictEqual(extension.hasChangelog(), false);
		await assert.rejects(extension.getChangelog(CancellationToken.None));
	});

	test('links to the release notes when the build has them', async () => {
		const extension = builtin('https://example.com/notes');
		assert.strictEqual(extension.hasChangelog(), true);
		assert.match(await extension.getChangelog(CancellationToken.None), /\(command:update\.showCurrentReleaseNotes\)/);
	});
});
