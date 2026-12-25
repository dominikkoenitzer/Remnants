/*---------------------------------------------------------------------------------------------
 *  Copyright (c) Microsoft Corporation. All rights reserved.
 *  Licensed under the MIT License. See License.txt in the project root for license information.
 *--------------------------------------------------------------------------------------------*/
import assert from 'assert';
import { ensureNoDisposablesAreLeakedInTestSuite } from '../../../../base/test/common/utils.js';
import { Extensions, IConfigurationRegistry } from '../../../configuration/common/configurationRegistry.js';
import { TestConfigurationService } from '../../../configuration/test/common/testConfigurationService.js';
import { Registry } from '../../../registry/common/platform.js';
import { TELEMETRY_SETTING_ID, TelemetryConfiguration, TelemetryLevel } from '../../common/telemetry.js';
import '../../common/telemetryService.js';
import { getTelemetryLevel } from '../../common/telemetryUtils.js';

suite('Telemetry default', () => {

	ensureNoDisposablesAreLeakedInTestSuite();

	const setting = () => Registry.as<IConfigurationRegistry>(Extensions.Configuration).getConfigurationProperties()[TELEMETRY_SETTING_ID];

	test('the setting is off until a person changes it', () => {
		assert.strictEqual(setting().default, TelemetryConfiguration.OFF);
		assert.strictEqual(getTelemetryLevel(new TestConfigurationService({ [TELEMETRY_SETTING_ID]: setting().default })), TelemetryLevel.NONE);
	});

	test('no text says that the product sends something', () => {
		const texts = [setting().markdownDescription, ...setting().enumDescriptions ?? []];
		assert.strictEqual(texts.length, 5);
		assert.deepStrictEqual(texts.filter(text => !text || /^Sends|data we collect|helps us/.test(text)), []);
	});
});
