/*---------------------------------------------------------------------------------------------
 *  Copyright (c) Microsoft Corporation. All rights reserved.
 *  Licensed under the MIT License. See License.txt in the project root for license information.
 *--------------------------------------------------------------------------------------------*/

import assert from 'assert';
import { ensureNoDisposablesAreLeakedInTestSuite } from '../../../../../base/test/common/utils.js';
import { Registry } from '../../../../../platform/registry/common/platform.js';
import { Extensions as ConfigurationExtensions, IConfigurationRegistry } from '../../../../../platform/configuration/common/configurationRegistry.js';
import { IConfigurationService } from '../../../../../platform/configuration/common/configuration.js';
import { IEditorService } from '../../../../services/editor/common/editorService.js';
import { IFileService } from '../../../../../platform/files/common/files.js';
import { IWorkspaceContextService, WorkbenchState } from '../../../../../platform/workspace/common/workspace.js';
import { ILifecycleService, StartupKind } from '../../../../services/lifecycle/common/lifecycle.js';
import { IWorkbenchLayoutService } from '../../../../services/layout/browser/layoutService.js';
import { IProductService } from '../../../../../platform/product/common/productService.js';
import { ICommandService } from '../../../../../platform/commands/common/commands.js';
import { IWorkbenchEnvironmentService } from '../../../../services/environment/common/environmentService.js';
import { IStorageService } from '../../../../../platform/storage/common/storage.js';
import { INotificationService } from '../../../../../platform/notification/common/notification.js';
import { IContextKeyService } from '../../../../../platform/contextkey/common/contextkey.js';
import { GettingStartedInput } from '../../browser/gettingStartedInput.js';
import { StartupPageRunnerContribution } from '../../browser/startupPage.js';
import '../../browser/gettingStarted.contribution.js';

suite('Startup page', () => {
	const store = ensureNoDisposablesAreLeakedInTestSuite();

	async function openedAtStartup(startupEditor: string): Promise<{ resource: unknown }[]> {
		const opened: { resource: unknown }[] = [];
		const configurationService = { inspect: (key: string) => key === 'workbench.startupEditor' ? { value: startupEditor, userValue: startupEditor } : {}, getValue: () => undefined };
		const editorService = { activeEditor: undefined, editors: [], openEditor: (editor: { resource: unknown }) => { opened.push(editor); }, onDidCloseEditor: () => ({ dispose() { } }) };
		const contextService = { getWorkbenchState: () => WorkbenchState.FOLDER, getWorkspace: () => ({ folders: [] }) };
		const lifecycleService = { when: () => Promise.resolve(), startupKind: StartupKind.NewWindow };
		const layoutService = { openedDefaultEditors: false, hasFocus: () => false };
		const productService = { enableTelemetry: false };
		const commandService = { executeCommand: () => Promise.resolve() };
		const environmentService = { skipWelcome: false };
		const storageService = { get: () => undefined };
		const contextKeyService = { getContextKeyValue: () => undefined };
		store.add(new StartupPageRunnerContribution(
			configurationService as unknown as IConfigurationService,
			editorService as unknown as IEditorService,
			{} as IFileService,
			contextService as unknown as IWorkspaceContextService,
			lifecycleService as unknown as ILifecycleService,
			layoutService as unknown as IWorkbenchLayoutService,
			productService as unknown as IProductService,
			commandService as unknown as ICommandService,
			environmentService as unknown as IWorkbenchEnvironmentService,
			storageService as unknown as IStorageService,
			{} as INotificationService,
			contextKeyService as unknown as IContextKeyService,
		));
		await new Promise(resolve => setTimeout(resolve, 0));
		return opened;
	}

	test('every offered start-up value has an answer', () => {
		const property = Registry.as<IConfigurationRegistry>(ConfigurationExtensions.Configuration).getConfigurationProperties()['workbench.startupEditor'];
		assert.deepStrictEqual(property.enum, ['none', 'welcomePage', 'readme', 'newUntitledFile', 'welcomePageInEmptyWorkbench', 'terminal']);
		assert.strictEqual(property.enumDescriptions?.length, property.enum?.length);
	});

	test('the onboarding setting describes what it does', () => {
		const property = Registry.as<IConfigurationRegistry>(ConfigurationExtensions.Configuration).getConfigurationProperties()['workbench.welcomePage.experimentalOnboarding'];
		assert.strictEqual(property.default, true);
		assert.ok(!String(property.description).includes('onboarding experience'));
		assert.ok(String(property.description).includes('first walkthrough'));
	});

	test('welcomePage opens the Welcome page', async () => {
		const opened = await openedAtStartup('welcomePage');
		assert.deepStrictEqual(opened.map(e => String(e.resource)), [String(GettingStartedInput.RESOURCE)]);
	});

	test('none opens nothing', async () => {
		assert.deepStrictEqual(await openedAtStartup('none'), []);
	});

	test('a stored agentSessionsWelcomePage value opens the Welcome page', async () => {
		const opened = await openedAtStartup('agentSessionsWelcomePage');
		assert.deepStrictEqual(opened.map(e => String(e.resource)), [String(GettingStartedInput.RESOURCE)]);
	});
});
