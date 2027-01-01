import test from 'node:test';
import assert from 'node:assert/strict';
import {updateCard} from '../../windows/ui/updates.js';
import {setLocalLanguage} from '../../windows/ui/i18n.js';

const target = { version: '1.2.3', kind: 'nsis', size: 120, system: 'signed', notes: {en:['<safe>']} };
for (const lang of ['en','zh-Hans']) {
  test(lang + ' separates verified download, queue, confirmation and recovery', () => {
    setLocalLanguage(lang);
    const view = {current:'1.0.0',target,ready:true};
    const card = (extra, pending) => updateCard({...view,...extra},pending);
    assert.doesNotMatch(card({}), /data-update="install"/);
    assert.match(card({installable:true}), /data-update="install"/);
    assert.match(card({installable:true}), /&lt;safe&gt;/);
    assert.doesNotMatch(card({installable:true,busy:true}), /data-update="install"/);
    assert.match(card({installable:true,busy:true}), /export|出包/i);
    assert.match(card({progress:60},'download'), /50%/);
    assert.doesNotMatch(card({progress:150},'download'), /125%/);
    assert.match(card({},'install'), /data-update="cancel"/);
    assert.match(card({target:null,recovery:'failed'}), /data-update="retry"/);
    assert.match(card({target:null,recovery:'success'}), /updated|更新成功/i);
  });
}
