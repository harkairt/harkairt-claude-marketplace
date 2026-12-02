const test = require('node:test');
const assert = require('node:assert/strict');
const { renderInline, renderMarkdown, plainText, formatAnswers, normalizeView, stepSize, validateInterview } = require('./core.js');

test('renderInline escapes raw HTML', () => {
  assert.equal(
    renderInline('<img src=x onerror="a()"> & \'q\''),
    '&lt;img src=x onerror=&quot;a()&quot;&gt; &amp; &#39;q&#39;'
  );
});

test('renderInline renders bold and both italic markers', () => {
  assert.equal(
    renderInline('a **bold** and *it* and _also it_'),
    'a <strong>bold</strong> and <em>it</em> and <em>also it</em>'
  );
});

test('renderInline keeps code spans literal and escaped', () => {
  assert.equal(
    renderInline('run `a **b** <c>` now'),
    'run <code>a **b** &lt;c&gt;</code> now'
  );
});

test('renderInline does not italicize underscores inside words', () => {
  assert.equal(renderInline('snake_case_name'), 'snake_case_name');
});

test('renderInline renders http and https links in a new tab', () => {
  assert.equal(
    renderInline('see [the **help**](https://commonmark.org/help/?a=1&b=2) now'),
    'see <a href="https://commonmark.org/help/?a=1&amp;b=2" target="_blank" rel="noopener">the <strong>help</strong></a> now'
  );
});

test('renderMarkdown splits paragraphs on blank lines and keeps line breaks', () => {
  assert.equal(
    renderMarkdown('First *line*\nsecond line\n\n\nNext <p>'),
    '<p>First <em>line</em><br>second line</p>\n<p>Next &lt;p&gt;</p>'
  );
});

test('renderMarkdown renders a multi-line blockquote with blank quote lines', () => {
  assert.equal(
    renderMarkdown('Intro\n\n> 🔸 1: Which **mode**?\n>\n> 💡 One by one\n\nAfter'),
    '<p>Intro</p>\n<blockquote><p>🔸 1: Which <strong>mode</strong>?</p>\n<p>💡 One by one</p></blockquote>\n<p>After</p>'
  );
});

test('renderMarkdown ends a blockquote at a line without a marker', () => {
  assert.equal(
    renderMarkdown('> quoted\nplain'),
    '<blockquote><p>quoted</p></blockquote>\n<p>plain</p>'
  );
});

test('renderMarkdown renders dash and star bullet lists', () => {
  assert.equal(
    renderMarkdown('Items:\n- a **b**\n* c\n\nEnd'),
    '<p>Items:</p>\n<ul><li>a <strong>b</strong></li><li>c</li></ul>\n<p>End</p>'
  );
});

test('renderMarkdown renders numbered lists', () => {
  assert.equal(
    renderMarkdown('1. one\n2. two\n10. ten'),
    '<ol><li>one</li><li>two</li><li>ten</li></ol>'
  );
});

test('renderMarkdown does not read bold at line start as a list', () => {
  assert.equal(renderMarkdown('**bold** start'), '<p><strong>bold</strong> start</p>');
});

test('renderMarkdown renders fenced code literally, blank lines included', () => {
  assert.equal(
    renderMarkdown('Run:\n```sh\npnpm --filter @innochat/vue test:e2e\n\n- <not a list> **x**\n```\nDone'),
    '<p>Run:</p>\n<pre><code>pnpm --filter @innochat/vue test:e2e\n\n- &lt;not a list&gt; **x**</code></pre>\n<p>Done</p>'
  );
});

test('renderMarkdown closes an unterminated fence at the end', () => {
  assert.equal(renderMarkdown('```\na'), '<pre><code>a</code></pre>');
});

test('renderMarkdown returns an empty string for missing input', () => {
  assert.equal(renderMarkdown(undefined), '');
  assert.equal(renderMarkdown('  \n '), '');
});

test('plainText removes inline markdown markers', () => {
  assert.equal(
    plainText('Where does the *Copy answers* button live, **really**, in `~/.claude/` and [docs](https://x.y)? _yes_'),
    'Where does the Copy answers button live, really, in ~/.claude/ and docs? yes'
  );
});

test('plainText keeps underscores inside words and plain angle brackets', () => {
  assert.equal(plainText('snake_case_name a < b'), 'snake_case_name a < b');
});

const sample = {
  title: 'Interview template: next round',
  questions: [
    {
      id: 'mode',
      question: 'Which mode opens **first**?',
      options: [
        { id: 'pager', label: 'One by one' },
        { id: 'list', label: 'List' }
      ]
    },
    {
      id: 'copy',
      question: 'Where does the *Copy answers* button live?',
      options: [{ id: 'summary', label: 'On the summary' }]
    }
  ]
};

test('formatAnswers lists each pick and marks unanswered questions as skipped', () => {
  assert.equal(
    formatAnswers(sample, { mode: { picks: ['list'], note: '' } }),
    'Answers: Interview template: next round\n' +
      '\n' +
      '1. Which mode opens first?\n' +
      '   → List\n' +
      '\n' +
      '2. Where does the Copy answers button live?\n' +
      '   → Skipped'
  );
});

test('formatAnswers joins picks in option order and indents note lines', () => {
  const data = {
    title: 'T',
    questions: [{
      id: 'keep',
      question: 'Keep?',
      multiple: true,
      options: [
        { id: 'type', label: 'The `typefaces`' },
        { id: 'layout', label: 'The layout' },
        { id: 'motion', label: 'The *motion*' }
      ]
    }]
  };
  assert.equal(
    formatAnswers(data, { keep: { picks: ['motion', 'type'], note: '  Keep the margin.\nDrop the italics.  \n' } }),
    'Answers: T\n' +
      '\n' +
      '1. Keep?\n' +
      '   → The typefaces; The motion\n' +
      '   Note: Keep the margin.\n' +
      '   Drop the italics.'
  );
});

test('formatAnswers shows only the note line for a question with a note and no pick', () => {
  assert.equal(
    formatAnswers(sample, { copy: { picks: [], note: 'In the footer.' }, mode: { picks: [], note: '   ' } }),
    'Answers: Interview template: next round\n' +
      '\n' +
      '1. Which mode opens first?\n' +
      '   → Skipped\n' +
      '\n' +
      '2. Where does the Copy answers button live?\n' +
      '   Note: In the footer.'
  );
});

test('renderInline leaves links with other schemes as plain text', () => {
  assert.equal(
    renderInline('[x](javascript:alert(1)) [y](data:text/html,hi)'),
    'x y'
  );
});

test('normalizeView restores the default layout from missing or invalid settings', () => {
  const defaults = { width: 1080, ratio: 45, context: 100, question: 100, options: 100, note: 100, intro: 100, introFont: 'page' };
  for (const raw of [undefined, null, false, 42, 'broken JSON', [], {}]) {
    assert.deepEqual(normalizeView(raw), defaults);
  }
  assert.deepEqual(normalizeView(defaults), defaults);
});

test('normalizeView clamps and snaps width and pane ratio to the slider ranges', () => {
  for (const [width, ratio, expectedWidth, expectedRatio] of [
    [599, 19, 600, 20],
    [601, 21, 600, 20],
    [641, 24, 640, 25],
    [1079, 44, 1080, 45],
    [1119, 49, 1120, 50],
    [1519, 66, 1520, 65],
    [1559, 69, 1560, 70],
    [5000, 90, 1560, 70]
  ]) {
    const view = normalizeView({ width, ratio });
    assert.equal(view.width, expectedWidth);
    assert.equal(view.ratio, expectedRatio);
  }
});

test('normalizeView snaps text sizes and restores invalid or missing fields', () => {
  assert.deepEqual(normalizeView({ context: 91, question: 106, options: 149, note: 79, intro: 121 }), {
    width: 1080, ratio: 45, context: 90, question: 110, options: 130, note: 80, intro: 120, introFont: 'page'
  });
  assert.deepEqual(normalizeView({ context: '110', question: NaN, options: Infinity, note: {}, intro: '90' }), {
    width: 1080, ratio: 45, context: 100, question: 100, options: 100, note: 100, intro: 100, introFont: 'page'
  });
});

test('normalizeView keeps a known intro font and restores an unknown one to the page font', () => {
  for (const font of ['page', 'serif', 'sans', 'mono']) {
    assert.equal(normalizeView({ introFont: font }).introFont, font);
  }
  for (const font of ['comic', '', 3, null, 'toString']) {
    assert.equal(normalizeView({ introFont: font }).introFont, 'page');
  }
});

test('stepSize moves one step at a time and stops at the limits', () => {
  const scale = [70, 80, 90, 100, 110, 120, 130];
  scale.forEach((value, i) => {
    assert.equal(stepSize(value, -1), scale[Math.max(0, i - 1)]);
    assert.equal(stepSize(value, 1), scale[Math.min(scale.length - 1, i + 1)]);
    assert.equal(normalizeView({ context: value }).context, value);
  });
  assert.equal(stepSize(101, -1), 100);
  assert.equal(stepSize(101, 1), 110);
  assert.equal(stepSize(undefined, 1), 110);
});

test('normalizeView clamps even very large finite sizes', () => {
  const view = normalizeView({ context: Number.MAX_VALUE, question: -Number.MAX_VALUE });
  assert.equal(view.context, 130);
  assert.equal(view.question, 70);
});

test('renderMarkdown maps context headings to h3 through h5 and keeps inline formatting', () => {
  assert.equal(
    renderMarkdown('Intro\n# **Scope**\n## Release\n> ### `v2` ###\n\n#### Literal'),
    '<p>Intro</p>\n<h3><strong>Scope</strong></h3>\n<h4>Release</h4>\n<blockquote><h5><code>v2</code></h5></blockquote>\n<p>#### Literal</p>'
  );
});

test('renderMarkdown renders a pipe table with inline content and aligned columns', () => {
  assert.equal(
    renderMarkdown('Intro\n| **Plan** | Window | Cost | Notes |\n:--- | :---: | ---: | ---\n`v2` | *Soon* | 20 | <today>\n\nAfter'),
    '<p>Intro</p>\n<div class="md-table"><table><thead><tr>' +
      '<th style="text-align: left"><strong>Plan</strong></th>' +
      '<th style="text-align: center">Window</th><th style="text-align: right">Cost</th><th>Notes</th>' +
      '</tr></thead><tbody><tr><td style="text-align: left"><code>v2</code></td>' +
      '<td style="text-align: center"><em>Soon</em></td><td style="text-align: right">20</td>' +
      '<td>&lt;today&gt;</td></tr></tbody></table></div>\n<p>After</p>'
  );
});

test('renderMarkdown handles escaped pipes and uneven table rows inside a quote', () => {
  assert.equal(
    renderMarkdown('> A | B\n> --- | ---\n> `x\\|y`\n> 1 | 2 | ignored\n> ### End'),
    '<blockquote><div class="md-table"><table><thead><tr><th>A</th><th>B</th></tr></thead>' +
      '<tbody><tr><td><code>x|y</code></td><td></td></tr><tr><td>1</td><td>2</td></tr></tbody>' +
      '</table></div>\n<h5>End</h5></blockquote>'
  );
});

test('renderMarkdown leaves invalid tables as text and omits the body of an empty table', () => {
  assert.equal(
    renderMarkdown('| A | B |\n| --- |\n| x |\n\n| A |\n| --- |'),
    '<p>| A | B |<br>| --- |<br>| x |</p>\n' +
      '<div class="md-table"><table><thead><tr><th>A</th></tr></thead></table></div>'
  );
});

function validInterview() {
  return {
    title: 'Release settings',
    intro: 'Choose settings for the next release.',
    questions: [{
      id: 'release',
      context: '> The build takes 8 minutes.',
      question: 'When do we release?',
      options: [
        { id: 'today', label: 'Today', recommended: false },
        { id: 'tomorrow', label: 'Tomorrow', recommended: true, detail: 'Allows another test run.' }
      ],
      notePlaceholder: 'Add a release date'
    }, {
      id: 'notify',
      question: 'Which channels get a notice?',
      multiple: true,
      options: [
        { id: 'today', label: 'Email', recommended: true },
        { id: 'chat', label: 'Chat', recommended: true }
      ]
    }]
  };
}

test('validateInterview accepts optional fields, independent picks, and option IDs reused across questions', () => {
  assert.deepEqual(validateInterview(validInterview()), []);
});

test('validateInterview requires an object, a title, and at least one question', () => {
  for (const data of [null, [], 'Interview']) {
    assert.deepEqual(validateInterview(data), ['Interview data must be an object.']);
  }
  assert.deepEqual(validateInterview({ title: '  ', questions: [] }), [
    'Title must be a non-empty string.',
    'Questions must be an array with at least one question.'
  ]);
});

test('validateInterview requires unique question IDs and non-empty question text', () => {
  const data = validInterview();
  data.questions[0].question = '   ';
  data.questions[1].id = data.questions[0].id;
  assert.deepEqual(validateInterview(data), [
    'Question 1: question must be a non-empty string.',
    'Question 2: id "release" duplicates an earlier question id.'
  ]);
});

test('validateInterview requires at least two options with unique IDs and labels', () => {
  const data = validInterview();
  data.questions[0].options[0].id = 'tomorrow';
  data.questions[0].options[0].label = '';
  data.questions[1].options.length = 1;
  assert.deepEqual(validateInterview(data), [
    'Question 1, option 1: label must be a non-empty string.',
    'Question 1, option 2: id "tomorrow" duplicates an earlier option id.',
    'Question 2: options must be an array with at least two options.'
  ]);
});

test('validateInterview rejects non-boolean flags and multiple recommendations for a single choice', () => {
  const data = validInterview();
  data.questions[0].options[0].recommended = true;
  data.questions[1].multiple = 'true';
  data.questions[1].options[1].recommended = 1;
  assert.deepEqual(validateInterview(data), [
    'Question 1: a single-choice question can have at most one recommended option.',
    'Question 2: multiple must be a boolean.',
    'Question 2, option 2: recommended must be a boolean.'
  ]);
});

test('validateInterview reports malformed entries, missing IDs, and non-string optional text', () => {
  const data = validInterview();
  data.intro = 12;
  delete data.questions[0].id;
  data.questions[0].context = null;
  data.questions[0].notePlaceholder = false;
  data.questions[0].options = [null, { label: 'Later', detail: [] }];
  data.questions[1] = 'Notify';
  assert.deepEqual(validateInterview(data), [
    'Intro must be a string.',
    'Question 1: id must be a non-empty string.',
    'Question 1: context must be a string.',
    'Question 1: notePlaceholder must be a string.',
    'Question 1, option 1: must be an object.',
    'Question 1, option 2: id must be a non-empty string.',
    'Question 1, option 2: detail must be a string.',
    'Question 2: must be an object.'
  ]);
});
