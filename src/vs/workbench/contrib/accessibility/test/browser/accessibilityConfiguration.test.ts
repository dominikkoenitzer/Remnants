/*---------------------------------------------------------------------------------------------
 *  Copyright (c) Microsoft Corporation. All rights reserved.
 *  Licensed under the MIT License. See License.txt in the project root for license information.
 *--------------------------------------------------------------------------------------------*/

import assert from 'assert';
import { ensureNoDisposablesAreLeakedInTestSuite } from '../../../../../base/test/common/utils.js';
import { Extensions, IConfigurationRegistry } from '../../../../../platform/configuration/common/configurationRegistry.js';
import { Registry } from '../../../../../platform/registry/common/platform.js';
import { registerAccessibilityConfiguration } from '../../browser/accessibilityConfiguration.js';

suite('Accessibility configuration', () => {
	ensureNoDisposablesAreLeakedInTestSuite();

	test('does not offer signals of removed chat and edit features', () => {
		registerAccessibilityConfiguration();
		const properties = Registry.as<IConfigurationRegistry>(Extensions.Configuration).getConfigurationProperties();
		const removed = [
			'accessibility.signals.chatRequestSent',
			'accessibility.signals.chatResponseReceived',
			'accessibility.signals.chatEditModifiedFile',
			'accessibility.signals.chatUserActionRequired',
			'accessibility.signals.editsKept',
			'accessibility.signals.editsUndone',
		];
		assert.deepStrictEqual(removed.filter(key => !!properties[key]), []);
		for (const kept of ['accessibility.signals.save', 'accessibility.signals.format', 'accessibility.signals.lineHasError', 'accessibility.signals.lineHasInlineSuggestion', 'accessibility.signals.voiceRecordingStarted', 'accessibility.signals.progress']) {
			assert.ok(properties[kept], kept);
		}
	});

	test('does not offer verbosity hints for removed chat places', () => {
		registerAccessibilityConfiguration();
		const properties = Registry.as<IConfigurationRegistry>(Extensions.Configuration).getConfigurationProperties();
		assert.deepStrictEqual(['accessibility.verbosity.sessionsChat', 'accessibility.verbosity.chatQuestionCarousel'].filter(key => !!properties[key]), []);
		for (const kept of ['accessibility.verbosity.terminal', 'accessibility.verbosity.diffEditor', 'accessibility.verbosity.find']) {
			assert.ok(properties[kept], kept);
		}
	});
});
