(function () {
  'use strict';

  var ESCAPES = { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' };

  function escapeHtml(text) {
    return String(text).replace(/[&<>"']/g, function (ch) { return ESCAPES[ch]; });
  }

  function renderEmphasis(html) {
    return html
      .replace(/\*\*(?=\S)([\s\S]*?\S)\*\*/g, '<strong>$1</strong>')
      .replace(/\*(?=\S)([^*]*?\S)\*/g, '<em>$1</em>')
      .replace(/(^|[^\w])_(?=\S)([^_]*?\S)_(?!\w)/g, '$1<em>$2</em>');
  }

  var LINK = /\[([^\]]+)\]\(((?:[^()\s]|\([^()\s]*\))+)\)/g;

  function renderText(text) {
    var links = [];
    var html = escapeHtml(text).replace(LINK, function (_, label, url) {
      var inner = renderEmphasis(label);
      links.push(/^https?:\/\//i.test(url)
        ? '<a href="' + url + '" target="_blank" rel="noopener">' + inner + '</a>'
        : inner);
      return '\u0000' + (links.length - 1) + '\u0000';
    });
    return renderEmphasis(html).replace(/\u0000(\d+)\u0000/g, function (_, n) { return links[n]; });
  }

  function renderInline(md) {
    var parts = String(md || '').split(/(`[^`]+`)/);
    return parts.map(function (part, i) {
      if (i % 2 === 1) return '<code>' + escapeHtml(part.slice(1, -1)) + '</code>';
      return renderText(part);
    }).join('');
  }

  function isBlank(line) {
    return /^\s*$/.test(line);
  }

  var QUOTE = /^\s*>\s?/;
  var LISTS = [
    { tag: 'ul', marker: /^\s*[-*]\s+/ },
    { tag: 'ol', marker: /^\s*\d+[.)]\s+/ }
  ];

  function listFor(line) {
    return LISTS.filter(function (list) { return list.marker.test(line); })[0];
  }

  var FENCE = /^\s*```/;
  var HEADING = /^\s*(#{1,3})(?:[ \t]+|$)(.*)$/;

  function startsBlock(line) {
    return FENCE.test(line) || QUOTE.test(line) || HEADING.test(line) || Boolean(listFor(line));
  }

  function tableCells(line) {
    var tokens = line.trim().replace(/^\|/, '').match(/\\.|[^\\|]+|[\\|]/g) || [];
    var cells = [''];
    tokens.forEach(function (token) {
      if (token === '|') cells.push('');
      else cells[cells.length - 1] += token === '\\|' ? '|' : token;
    });
    if (tokens[tokens.length - 1] === '|') cells.pop();
    return cells.map(function (cell) { return cell.trim(); });
  }

  function tableAt(lines, index) {
    var header = lines[index];
    var separator = lines[index + 1];
    if (!separator || !(header.includes('|') || separator.includes('|'))) return null;
    var rules = tableCells(separator);
    if (!rules.every(function (rule) { return /^:?-+:?$/.test(rule); })) return null;
    var columns = tableCells(header);
    return columns.length === rules.length ? { columns: columns, rules: rules } : null;
  }

  function renderTable(table, rows) {
    var alignments = table.rules.map(function (rule) {
      var left = rule.startsWith(':');
      if (rule.endsWith(':')) return left ? 'center' : 'right';
      return left ? 'left' : '';
    });

    function renderRow(tag, cells) {
      return '<tr>' + alignments.map(function (alignment, i) {
        var style = alignment ? ' style="text-align: ' + alignment + '"' : '';
        return '<' + tag + style + '>' + renderInline(cells[i]) + '</' + tag + '>';
      }).join('') + '</tr>';
    }

    return '<div class="md-table"><table><thead>' + renderRow('th', table.columns) + '</thead>' +
      (rows.length ? '<tbody>' + rows.map(function (row) { return renderRow('td', row); }).join('') + '</tbody>' : '') +
      '</table></div>';
  }

  function renderBlocks(lines) {
    var out = [];
    var i = 0;
    while (i < lines.length) {
      if (isBlank(lines[i])) { i++; continue; }
      if (FENCE.test(lines[i])) {
        var code = [];
        i++;
        while (i < lines.length && !FENCE.test(lines[i])) code.push(lines[i++]);
        i++;
        out.push('<pre><code>' + escapeHtml(code.join('\n')) + '</code></pre>');
        continue;
      }
      if (QUOTE.test(lines[i])) {
        var quoted = [];
        while (i < lines.length && QUOTE.test(lines[i])) quoted.push(lines[i++].replace(QUOTE, ''));
        out.push('<blockquote>' + renderBlocks(quoted) + '</blockquote>');
        continue;
      }
      var list = listFor(lines[i]);
      if (list) {
        var items = [];
        while (i < lines.length && listFor(lines[i]) === list) {
          items.push('<li>' + renderInline(lines[i++].replace(list.marker, '').trim()) + '</li>');
        }
        out.push('<' + list.tag + '>' + items.join('') + '</' + list.tag + '>');
        continue;
      }
      var heading = HEADING.exec(lines[i]);
      if (heading) {
        var tag = 'h' + (heading[1].length + 2);
        var title = heading[2].replace(/(?:^|[ \t]+)#+[ \t]*$/, '').trim();
        out.push('<' + tag + '>' + renderInline(title) + '</' + tag + '>');
        i++;
        continue;
      }
      var table = tableAt(lines, i);
      if (table) {
        var rows = [];
        i += 2;
        while (i < lines.length && !isBlank(lines[i]) && !startsBlock(lines[i])) rows.push(tableCells(lines[i++]));
        out.push(renderTable(table, rows));
        continue;
      }
      var para = [lines[i++].trim()];
      while (i < lines.length && !isBlank(lines[i]) && !startsBlock(lines[i]) && !tableAt(lines, i)) {
        para.push(lines[i++].trim());
      }
      out.push('<p>' + para.map(renderInline).join('<br>') + '</p>');
    }
    return out.join('\n');
  }

  function renderMarkdown(md) {
    return renderBlocks(String(md || '').replace(/\r\n?/g, '\n').split('\n'));
  }

  var UNESCAPES = { '&amp;': '&', '&lt;': '<', '&gt;': '>', '&quot;': '"', '&#39;': "'" };

  function plainText(md) {
    return renderInline(md)
      .replace(/<[^>]*>/g, '')
      .replace(/&(amp|lt|gt|quot|#39);/g, function (entity) { return UNESCAPES[entity]; });
  }

  function formatQuestion(question, answer, index) {
    var picks = (answer && answer.picks) || [];
    var labels = question.options
      .filter(function (option) { return picks.indexOf(option.id) !== -1; })
      .map(function (option) { return plainText(option.label); });
    var note = String((answer && answer.note) || '').trim();
    var lines = [(index + 1) + '. ' + plainText(question.question)];
    if (labels.length || !note) lines.push('   → ' + (labels.length ? labels.join('; ') : 'Skipped'));
    if (note) {
      note.split(/\r?\n/).forEach(function (line, n) {
        lines.push(('   ' + (n === 0 ? 'Note: ' : '') + line).replace(/\s+$/, ''));
      });
    }
    return lines.join('\n');
  }

  function formatAnswers(data, answers) {
    var blocks = data.questions.map(function (question, index) {
      return formatQuestion(question, (answers || {})[question.id], index);
    });
    return ['Answers: ' + data.title].concat(blocks).join('\n\n');
  }

  function isRecord(value) {
    return value !== null && typeof value === 'object' && !Array.isArray(value);
  }

  function hasText(value) {
    return typeof value === 'string' && value.trim().length > 0;
  }

  function validateInterview(data) {
    if (!isRecord(data)) return ['Interview data must be an object.'];

    var errors = [];
    var questionIds = new Set();

    function checkId(id, ids, kind, where) {
      if (!hasText(id)) errors.push(where + ': id must be a non-empty string.');
      else if (ids.has(id)) errors.push(where + ': id ' + JSON.stringify(id) + ' duplicates an earlier ' + kind + ' id.');
      else ids.add(id);
    }

    function checkOptional(value, type, field) {
      if (value !== undefined && typeof value !== type) {
        errors.push(field + ' must be a ' + type + '.');
      }
    }

    if (!hasText(data.title)) errors.push('Title must be a non-empty string.');
    checkOptional(data.intro, 'string', 'Intro');
    if (!Array.isArray(data.questions) || !data.questions.length) {
      errors.push('Questions must be an array with at least one question.');
      return errors;
    }

    data.questions.forEach(function (question, index) {
      var where = 'Question ' + (index + 1);
      if (!isRecord(question)) {
        errors.push(where + ': must be an object.');
        return;
      }
      checkId(question.id, questionIds, 'question', where);
      if (!hasText(question.question)) errors.push(where + ': question must be a non-empty string.');
      checkOptional(question.context, 'string', where + ': context');
      checkOptional(question.multiple, 'boolean', where + ': multiple');
      checkOptional(question.notePlaceholder, 'string', where + ': notePlaceholder');

      if (!Array.isArray(question.options) || question.options.length < 2) {
        errors.push(where + ': options must be an array with at least two options.');
      }
      if (!Array.isArray(question.options)) return;

      var optionIds = new Set();
      var recommended = 0;
      question.options.forEach(function (option, optionIndex) {
        var optionWhere = where + ', option ' + (optionIndex + 1);
        if (!isRecord(option)) {
          errors.push(optionWhere + ': must be an object.');
          return;
        }
        checkId(option.id, optionIds, 'option', optionWhere);
        if (!hasText(option.label)) errors.push(optionWhere + ': label must be a non-empty string.');
        checkOptional(option.detail, 'string', optionWhere + ': detail');
        checkOptional(option.recommended, 'boolean', optionWhere + ': recommended');
        if (option.recommended === true) recommended++;
      });

      if ((question.multiple === undefined || question.multiple === false) && recommended > 1) {
        errors.push(where + ': a single-choice question can have at most one recommended option.');
      }
    });
    return errors;
  }

  var SIZE_STEPS = [70, 80, 90, 100, 110, 120, 130];
  var INTRO_FONTS = ['page', 'serif', 'sans', 'mono'];

  var MIN_SIZE = SIZE_STEPS[0];
  var MAX_SIZE = SIZE_STEPS[SIZE_STEPS.length - 1];

  function snap(value, min, max, step, fallback) {
    if (!Number.isFinite(value)) return fallback;
    var clamped = Math.max(min, Math.min(max, value));
    return min + Math.round((clamped - min) / step) * step;
  }

  function snapSize(value) {
    if (!Number.isFinite(value)) return 100;
    var clamped = Math.max(MIN_SIZE, Math.min(MAX_SIZE, value));
    return SIZE_STEPS.reduce(function (nearest, size) {
      return Math.abs(clamped - size) < Math.abs(clamped - nearest) ? size : nearest;
    });
  }

  function normalizeView(raw) {
    var view = raw && typeof raw === 'object' && !Array.isArray(raw) ? raw : {};
    return {
      width: snap(view.width, 600, 1560, 40, 1080),
      ratio: snap(view.ratio, 20, 70, 5, 45),
      context: snapSize(view.context),
      question: snapSize(view.question),
      options: snapSize(view.options),
      note: snapSize(view.note),
      intro: snapSize(view.intro),
      introFont: INTRO_FONTS.includes(view.introFont) ? view.introFont : 'page'
    };
  }

  function stepSize(value, dir) {
    var current = Number.isFinite(value) ? value : 100;
    if (dir > 0) return SIZE_STEPS.find(function (size) { return size > current; }) || MAX_SIZE;
    if (dir < 0) return SIZE_STEPS.findLast(function (size) { return size < current; }) || MIN_SIZE;
    return snapSize(current);
  }

  var api = {
    renderMarkdown: renderMarkdown,
    renderInline: renderInline,
    plainText: plainText,
    formatAnswers: formatAnswers,
    validateInterview: validateInterview,
    normalizeView: normalizeView,
    stepSize: stepSize
  };

  if (typeof module !== 'undefined') module.exports = api; else window.InterviewCore = api;
})();
