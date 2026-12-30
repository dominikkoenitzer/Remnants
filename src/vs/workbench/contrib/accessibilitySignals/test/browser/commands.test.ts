/*---------------------------------------------------------------------------------------------
 *  Copyright (c) Microsoft Corporation. All rights reserved.
 *  Licensed under the MIT License. See License.txt in the project root for license information.
 *--------------------------------------------------------------------------------------------*/

import assert from 'assert';
import { ensureNoDisposablesAreLeakedInTestSuite } from '../../../../../base/test/common/utils.js';
import { IAccessibilityService } from '../../../../../platform/accessibility/common/accessibility.js';
import { AccessibilitySignal, IAccessibilitySignalService } from '../../../../../platform/accessibilitySignal/browser/accessibilitySignalService.js';
import { IConfigurationService } from '../../../../../platform/configuration/common/configuration.js';
import { ServicesAccessor } from '../../../../../platform/instantiation/common/instantiation.js';
import { IQuickInputService } from '../../../../../platform/quickinput/common/quickInput.js';
import { IPreferencesService } from '../../../../services/preferences/common/preferences.js';
import { ShowAccessibilityAnnouncementHelp, ShowSignalSoundHelp } from '../../browser/commands.js';

// Signals of the removed chat and agent editing features; nothing can play them.
const removedSignalKeys = [
	'accessibility.signals.chatRequestSent',
	'accessibility.signals.chatResponseReceived',
	'accessibility.signals.chatEditModifiedFile',
	'accessibility.signals.chatUserActionRequired',
	'accessibility.signals.editsKept',
	'accessibility.signals.editsUndone',
];

interface IPickItem { label: string; signal: AccessibilitySignal }

class FakeQuickPick {
	items: IPickItem[] = [];
	selectedItems: IPickItem[] = [];
	activeItems: IPickItem[] = [];
	placeholder = '';
	canSelectMany = false;
	private readonly acceptListeners: (() => void)[] = [];
	private readonly hideListeners: (() => void)[] = [];
	onDidAccept(l: () => void) { this.acceptListeners.push(l); return { dispose() { } }; }
	onDidHide(l: () => void) { this.hideListeners.push(l); return { dispose() { } }; }
	onDidTriggerItemButton() { return { dispose() { } }; }
	onDidChangeActive() { return { dispose() { } }; }
	async show() { }
	hide() { this.hideListeners.forEach(l => l()); }
	dispose() { }
	accept() { this.acceptListeners.forEach(l => l()); }
}

function createAccessor(screenReaderOptimized: boolean) {
	// A fresh profile: nothing stored yet.
	const stored = new Map<string, unknown>();
	const writtenKeys: string[] = [];
	const quickPicks: FakeQuickPick[] = [];
	const getValue = (key: string): unknown => {
		if (stored.has(key)) {
			return stored.get(key);
		}
		const dot = key.lastIndexOf('.');
		const parent = dot > 0 ? stored.get(key.substring(0, dot)) as Record<string, unknown> | undefined : undefined;
		return parent ? parent[key.substring(dot + 1)] : undefined;
	};
	const services = new Map<unknown, unknown>([
		[IAccessibilitySignalService, {
			isSoundEnabled: () => false,
			isAnnouncementEnabled: () => false,
			playSound: async () => { },
		}],
		[IQuickInputService, { createQuickPick: () => { const qp = new FakeQuickPick(); quickPicks.push(qp); return qp; } }],
		[IConfigurationService, {
			getValue: (key: string) => getValue(key) ?? {},
			updateValue: async (key: string, value: unknown) => { writtenKeys.push(key); stored.set(key, value); },
		}],
		[IAccessibilityService, { isScreenReaderOptimized: () => screenReaderOptimized }],
		[IPreferencesService, { openUserSettings: async () => undefined }],
	]);
	const accessor = { get: (id: unknown) => services.get(id) } as unknown as ServicesAccessor;
	return { accessor, writtenKeys, quickPicks };
}

suite('Accessibility signal pickers', () => {
	ensureNoDisposablesAreLeakedInTestSuite();

	test('sound list offers only signals that can still play', async () => {
		const { accessor, quickPicks } = createAccessor(true);
		await new ShowSignalSoundHelp().run(accessor);
		const keys = quickPicks[0].items.map(i => i.signal.settingsKey);
		quickPicks[0].hide();
		assert.deepStrictEqual(keys.filter(k => removedSignalKeys.includes(k)), []);
		for (const kept of ['accessibility.signals.save', 'accessibility.signals.format', 'accessibility.signals.lineHasError', 'accessibility.signals.lineHasInlineSuggestion', 'accessibility.signals.voiceRecordingStarted']) {
			assert.ok(keys.includes(kept), kept);
		}
	});

	test('sound list does not write settings for removed signals', async () => {
		for (const selectAll of [true, false]) {
			const { accessor, quickPicks, writtenKeys } = createAccessor(true);
			await new ShowSignalSoundHelp().run(accessor);
			const qp = quickPicks[0];
			qp.selectedItems = selectAll ? qp.items : [];
			qp.accept();
			assert.deepStrictEqual(writtenKeys.filter(k => removedSignalKeys.includes(k)), []);
			assert.ok(writtenKeys.includes('accessibility.signals.save'));
		}
	});

	test('announcement list offers only signals that can still play', async () => {
		const { accessor, quickPicks } = createAccessor(true);
		await new ShowAccessibilityAnnouncementHelp().run(accessor);
		const keys = quickPicks[0].items.map(i => i.signal.settingsKey);
		quickPicks[0].hide();
		assert.deepStrictEqual(keys.filter(k => removedSignalKeys.includes(k)), []);
		assert.ok(keys.includes('accessibility.signals.save'));
	});

	test('announcement list does not write settings for removed signals', async () => {
		for (const selectAll of [true, false]) {
			const { accessor, quickPicks, writtenKeys } = createAccessor(true);
			await new ShowAccessibilityAnnouncementHelp().run(accessor);
			const qp = quickPicks[0];
			qp.selectedItems = selectAll ? qp.items : [];
			qp.accept();
			assert.deepStrictEqual(writtenKeys.filter(k => removedSignalKeys.includes(k)), []);
			assert.ok(writtenKeys.includes('accessibility.signals.save'));
		}
	});
});
