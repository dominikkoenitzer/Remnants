/*---------------------------------------------------------------------------------------------
 *  Copyright (c) Microsoft Corporation. All rights reserved.
 *  Licensed under the MIT License. See License.txt in the project root for license information.
 *--------------------------------------------------------------------------------------------*/

import assert from 'assert';
import { ensureNoDisposablesAreLeakedInTestSuite } from '../../../../../base/test/common/utils.js';
import { InMemoryStorageService, IS_NEW_KEY, StorageScope, StorageTarget } from '../../../../../platform/storage/common/storage.js';
import { IViewContainerModel, IViewDescriptorService, ViewContainer } from '../../../../common/views.js';
import { IStatusbarService } from '../../../../services/statusbar/browser/statusbar.js';
import { RemnantsQuietStartContribution } from '../../browser/remnantsQuietStart.contribution.js';

const STATUS_ENTRIES = ['status.host', 'status.editor.indentation', 'status.editor.encoding', 'status.editor.eol', 'status.scm.1'];

suite('RemnantsQuietStart', () => {
	const disposables = ensureNoDisposablesAreLeakedInTestSuite();

	let storageService: InMemoryStorageService;
	let hiddenEntries: string[];
	let hiddenViews: string[];
	let statusbarService: IStatusbarService;
	let viewDescriptorService: IViewDescriptorService;

	setup(() => {
		storageService = disposables.add(new InMemoryStorageService());
		hiddenEntries = [];
		hiddenViews = [];
		statusbarService = {
			updateEntryVisibility: (id: string, visible: boolean) => { if (!visible) { hiddenEntries.push(id); } }
		} as unknown as IStatusbarService;
		const model = {
			allViewDescriptors: [{ id: 'outline' }, { id: 'timeline' }],
			setVisible: (id: string, visible: boolean) => { if (!visible) { hiddenViews.push(id); } }
		} as unknown as IViewContainerModel;
		const explorer = { id: 'workbench.view.explorer' } as ViewContainer;
		viewDescriptorService = {
			getViewContainerById: (id: string) => id === explorer.id ? explorer : null,
			getViewContainerModel: () => model
		} as unknown as IViewDescriptorService;
	});

	function setProfileIsNew(isNew: boolean): void {
		storageService.store(IS_NEW_KEY, isNew, StorageScope.PROFILE, StorageTarget.MACHINE);
	}

	function start(): void {
		disposables.add(new RemnantsQuietStartContribution(storageService, statusbarService, viewDescriptorService));
	}

	test('a profile that existed before the quiet start keeps its status bar entries and views', () => {
		setProfileIsNew(false);
		start();
		assert.deepStrictEqual(hiddenEntries, []);
		assert.deepStrictEqual(hiddenViews, []);
		assert.strictEqual(storageService.getBoolean('remnants.quietStart.v1', StorageScope.PROFILE), true);
	});

	test('a profile without the new marker is treated as existing', () => {
		start();
		assert.deepStrictEqual(hiddenEntries, []);
		assert.deepStrictEqual(hiddenViews, []);
	});

	test('a new profile gets the quiet start', () => {
		setProfileIsNew(true);
		start();
		assert.deepStrictEqual(hiddenEntries, STATUS_ENTRIES);
		assert.deepStrictEqual(hiddenViews, ['outline', 'timeline']);
		assert.strictEqual(storageService.getBoolean('remnants.quietStart.v1', StorageScope.PROFILE), true);
	});

	test('a second start changes nothing', () => {
		setProfileIsNew(true);
		start();
		hiddenEntries = [];
		hiddenViews = [];
		start();
		assert.deepStrictEqual(hiddenEntries, []);
		assert.deepStrictEqual(hiddenViews, []);
	});
});
