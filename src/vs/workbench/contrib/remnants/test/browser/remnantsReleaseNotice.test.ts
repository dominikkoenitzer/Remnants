/*---------------------------------------------------------------------------------------------
 *  Copyright (c) Microsoft Corporation. All rights reserved.
 *  Licensed under the MIT License. See License.txt in the project root for license information.
 *--------------------------------------------------------------------------------------------*/

import assert from 'assert';
import { ensureNoDisposablesAreLeakedInTestSuite } from '../../../../../base/test/common/utils.js';
import { TestConfigurationService } from '../../../../../platform/configuration/test/common/testConfigurationService.js';
import { Extensions as ConfigurationExtensions, IConfigurationRegistry } from '../../../../../platform/configuration/common/configurationRegistry.js';
import { NullLogService } from '../../../../../platform/log/common/log.js';
import { INotificationService } from '../../../../../platform/notification/common/notification.js';
import { IOpenerService } from '../../../../../platform/opener/common/opener.js';
import { IProductService } from '../../../../../platform/product/common/productService.js';
import { Registry } from '../../../../../platform/registry/common/platform.js';
import { IRequestOptions } from '../../../../../base/parts/request/common/request.js';
import { IRequestService } from '../../../../../platform/request/common/request.js';
import { InMemoryStorageService } from '../../../../../platform/storage/common/storage.js';
import { RemnantsReleaseNotice } from '../../browser/remnantsReleaseNotice.contribution.js';
import { CHECK_FOR_UPDATES_SETTING } from '../../common/remnantsReleaseNotice.js';

suite('RemnantsReleaseNotice', () => {
	const disposables = ensureNoDisposablesAreLeakedInTestSuite();

	let requests: string[];
	let requestService: IRequestService;
	const productService = { downloadUrl: 'https://downloads.example.com', version: '1.0.0', nameLong: 'Remnants' } as IProductService;

	setup(() => {
		requests = [];
		// The answer never comes, so only the request itself is seen.
		requestService = { request: (options: IRequestOptions) => { requests.push(options.url!); return new Promise(() => { }); } } as unknown as IRequestService;
	});

	// Settings as the nested tree the configuration service keeps.
	function start(checkForUpdates?: boolean, updateMode?: string): void {
		const configurationService = new TestConfigurationService({ remnants: { checkForUpdates }, update: { mode: updateMode } });
		const storageService = disposables.add(new InMemoryStorageService());
		disposables.add(new RemnantsReleaseNotice(configurationService, storageService, requestService, productService, {} as INotificationService, {} as IOpenerService, new NullLogService()));
	}

	test('the setting is off by default', () => {
		const property = Registry.as<IConfigurationRegistry>(ConfigurationExtensions.Configuration).getConfigurationProperties()[CHECK_FOR_UPDATES_SETTING];
		assert.strictEqual(property?.default, false);
	});

	test('no request while the setting is unset', () => {
		start();
		assert.deepStrictEqual(requests, []);
	});

	test('no request while the setting is off', () => {
		start(false);
		assert.deepStrictEqual(requests, []);
	});

	test('no request while update.mode is none or manual', () => {
		start(true, 'none');
		start(true, 'manual');
		assert.deepStrictEqual(requests, []);
	});

	test('one request to the download site when the setting is on', () => {
		start(true);
		assert.deepStrictEqual(requests, ['https://downloads.example.com/latest']);
	});
});
