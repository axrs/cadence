/// The script and the stylesheet of the built-in OpenAPI viewer.
///
/// The app serves these files beside the HTML page of `OpenApiUi.builtIn`. The script reads the OpenAPI document
/// and writes each value with `textContent`. It never uses `innerHTML`. It reads only the document, and it sends no request to an operation of the API.
library;

/// The files of the built-in viewer.
abstract final class OpenApiViewerFiles {
  /// The script of the viewer.
  ///
  /// The script reads the relative URL of the document from the attribute `data-document` of the `body`.
  static const script = r'''
'use strict';
(function () {
  var body = document.body;
  var root = document.getElementById('viewer');
  var spec = null;

  function el(tag, cls, text) {
    var node = document.createElement(tag);
    if (cls) node.className = cls;
    if (text !== undefined && text !== null) node.textContent = String(text);
    return node;
  }

  function add(parent) {
    for (var i = 1; i < arguments.length; i++) {
      var child = arguments[i];
      if (child) parent.appendChild(child);
    }
    return parent;
  }

  function extension(value, suffix) {
    if (!value || typeof value !== 'object') return undefined;
    var keys = Object.keys(value);
    for (var i = 0; i < keys.length; i++) {
      var key = keys[i];
      if (key.indexOf('x-') === 0 && key.slice(-suffix.length) === suffix) return value[key];
    }
    return undefined;
  }

  // The extension `x-<namespace>` of a schema: an object with `patternName` or `discriminator`.
  function named(value) {
    if (!value || typeof value !== 'object') return undefined;
    var keys = Object.keys(value);
    for (var i = 0; i < keys.length; i++) {
      var item = value[keys[i]];
      if (keys[i].indexOf('x-') === 0 && item && typeof item === 'object' && !Array.isArray(item)) return item;
    }
    return undefined;
  }

  function refName(ref) {
    return typeof ref === 'string' ? ref.split('/').pop() : '';
  }

  function resolve(schema) {
    if (schema && typeof schema.$ref === 'string' && spec.components && spec.components.schemas) {
      return spec.components.schemas[refName(schema.$ref)] || schema;
    }
    return schema;
  }

  function typeText(schema) {
    if (!schema || typeof schema !== 'object') return 'any';
    if (schema.$ref) return refName(schema.$ref);
    if (schema.const !== undefined) return 'const ' + JSON.stringify(schema.const);
    if (schema.enum) return 'one of ' + schema.enum.map(function (v) { return JSON.stringify(v); }).join(', ');
    var type = Array.isArray(schema.type) ? schema.type.join(' | ') : schema.type;
    if (type === 'array' && schema.items) return 'array of ' + typeText(schema.items);
    if (schema.oneOf) return 'one of ' + schema.oneOf.length + ' shapes';
    if (schema.anyOf) return 'any of ' + schema.anyOf.length + ' shapes';
    if (schema.allOf) return 'all of ' + schema.allOf.length + ' shapes';
    return type || (schema.properties ? 'object' : 'any');
  }

  function rules(schema) {
    var out = [];
    if (!schema || typeof schema !== 'object') return out;
    var extra = named(schema);
    if (schema.format) out.push('format ' + schema.format);
    if (extra && extra.patternName) out.push(extra.patternName);
    else if (schema.pattern) out.push('pattern ' + schema.pattern);
    if (schema.minLength !== undefined) out.push('min length ' + schema.minLength);
    if (schema.maxLength !== undefined) out.push('max length ' + schema.maxLength);
    if (schema.minimum !== undefined) out.push('min ' + schema.minimum);
    if (schema.maximum !== undefined) out.push('max ' + schema.maximum);
    if (schema.exclusiveMinimum !== undefined) out.push('> ' + schema.exclusiveMinimum);
    if (schema.exclusiveMaximum !== undefined) out.push('< ' + schema.exclusiveMaximum);
    if (schema.minItems !== undefined) out.push('min items ' + schema.minItems);
    if (schema.maxItems !== undefined) out.push('max items ' + schema.maxItems);
    if (schema.default !== undefined) out.push('default ' + JSON.stringify(schema.default));
    if (schema.additionalProperties === false) out.push('no other keys');
    if (schema.deprecated) out.push('deprecated');
    if (schema.readOnly) out.push('read only');
    if (extra && extra.discriminator) out.push('discriminator ' + extra.discriminator);
    return out;
  }

  function schemaView(schema, depth, seen) {
    var box = el('div', 'schema');
    if (!schema || typeof schema !== 'object') return box;
    if (schema.$ref) {
      var name = refName(schema.$ref);
      var link = el('a', 'ref', name);
      link.href = '#schema-' + name;
      add(box, link);
      if (depth < 6 && seen.indexOf(name) < 0) {
        var more = el('details', 'nested');
        add(more, el('summary', null, 'Show ' + name));
        add(more, schemaView(resolve(schema), depth + 1, seen.concat([name])));
        add(box, more);
      }
      return box;
    }
    if (schema.title) add(box, el('div', 'title', schema.title));
    if (schema.description) add(box, el('p', 'description', schema.description));
    var facts = rules(schema);
    if (facts.length) add(box, el('div', 'rules', facts.join(' · ')));
    if (schema.examples && schema.examples.length) {
      add(box, el('div', 'example', 'Example: ' + schema.examples.map(function (v) { return JSON.stringify(v); }).join(', ')));
    }
    if (depth > 8) return box;
    if (schema.properties) {
      var required = schema.required || [];
      var list = el('ul', 'properties');
      Object.keys(schema.properties).forEach(function (key) {
        var child = schema.properties[key];
        var item = el('li');
        var head = el('div', 'property');
        add(head, el('code', 'name', key), el('span', 'type', typeText(child)));
        if (required.indexOf(key) >= 0) add(head, el('span', 'required', 'required'));
        add(item, head, schemaView(child, depth + 1, seen));
        add(list, item);
      });
      add(box, list);
    }
    if (schema.items && (schema.items.properties || schema.items.$ref || schema.items.oneOf)) {
      add(box, el('div', 'label', 'Each item'), schemaView(schema.items, depth + 1, seen));
    }
    ['oneOf', 'anyOf', 'allOf'].forEach(function (key) {
      if (!schema[key]) return;
      var list = el('ol', 'variants');
      schema[key].forEach(function (variant) {
        var item = el('li');
        if (!variant.title) add(item, el('div', 'type', typeText(variant)));
        add(item, schemaView(variant, depth + 1, seen));
        add(list, item);
      });
      add(box, el('div', 'label', key === 'oneOf' ? 'One of' : key === 'anyOf' ? 'Any of' : 'All of'), list);
    });
    return box;
  }

  function contentView(content) {
    var box = el('div', 'content');
    Object.keys(content || {}).forEach(function (type) {
      var media = content[type] || {};
      add(box, el('div', 'media', type), schemaView(media.schema, 0, []));
      if (media.example !== undefined) add(box, el('pre', 'example', JSON.stringify(media.example, null, 2)));
    });
    return box;
  }

  function parametersView(parameters) {
    var table = el('table', 'parameters');
    var head = el('tr');
    ['Name', 'In', 'Type', 'Rules'].forEach(function (name) { add(head, el('th', null, name)); });
    add(table, head);
    parameters.forEach(function (parameter) {
      var row = el('tr');
      var name = el('td');
      add(name, el('code', null, parameter.name));
      if (parameter.required) add(name, el('span', 'required', 'required'));
      var schema = parameter.schema || {};
      var facts = rules(schema);
      if (schema.examples && schema.examples.length) facts.push('example ' + JSON.stringify(schema.examples[0]));
      if (parameter.description) facts.unshift(parameter.description);
      add(row, name, el('td', null, parameter.in), el('td', null, typeText(schema)), el('td', null, facts.join(' · ')));
      add(table, row);
    });
    return table;
  }

  function operationView(path, method, operation) {
    var box = el('details', 'operation');
    box.id = 'operation-' + (operation.operationId || method + path);
    var summary = el('summary');
    add(summary, el('span', 'method method-' + method, method.toUpperCase()), el('code', 'path', path),
      el('span', 'summary', operation.summary || operation.operationId || ''));
    if (operation.deprecated) add(summary, el('span', 'deprecated', 'deprecated'));
    add(box, summary);
    var inside = el('div', 'inside');
    if (operation.operationId) add(inside, el('div', 'operation-id', 'Operation ' + operation.operationId));
    if (operation.description) add(inside, el('p', 'description', operation.description));
    if (operation.security && operation.security.length) {
      var needs = operation.security.map(function (entry) {
        return Object.keys(entry).map(function (scheme) {
          var scopes = entry[scheme] || [];
          return scopes.length ? scheme + ' (' + scopes.join(', ') + ')' : scheme;
        }).join(' and ');
      }).filter(function (text) { return text; });
      if (needs.length) add(inside, el('div', 'security', 'Authentication: ' + needs.join(' or ')));
    }
    if (operation.parameters && operation.parameters.length) {
      add(inside, el('h4', null, 'Parameters'), parametersView(operation.parameters));
    }
    if (operation.requestBody) {
      var request = add(el('div'), el('h4', null, 'Request body' + (operation.requestBody.required ? ' (required)' : '')));
      add(inside, request, contentView(operation.requestBody.content));
    }
    var responses = operation.responses || {};
    var codes = Object.keys(responses);
    if (codes.length) {
      add(inside, el('h4', null, 'Responses'));
      codes.forEach(function (code) {
        var response = responses[code] || {};
        var item = el('div', 'response');
        add(item, el('span', 'status status-' + code.charAt(0), code), el('span', 'description', response.description || ''));
        var issues = extension(response, '-issues');
        if (Array.isArray(issues) && issues.length) {
          var list = el('ul', 'issues');
          issues.forEach(function (issue) { add(list, add(el('li'), el('code', null, issue))); });
          add(item, list);
        }
        if (response.headers && Object.keys(response.headers).length) {
          add(item, el('div', 'headers', 'Headers: ' + Object.keys(response.headers).join(', ')));
        }
        if (response.content) add(item, contentView(response.content));
        add(inside, item);
      });
    }
    add(box, inside);
    box.dataset.search = [path, method, operation.operationId || '', operation.summary || ''].join(' ').toLowerCase();
    return box;
  }

  function groupOf(path, operation) {
    if (operation.tags && operation.tags.length) return operation.tags[0];
    var first = path.split('/').filter(function (part) { return part; })[0];
    return first || '/';
  }

  function render() {
    root.textContent = '';
    var info = spec.info || {};
    var header = el('header');
    add(header, el('h1', null, info.title || 'API'),
      el('div', 'version', 'Version ' + (info.version || '') + ' · OpenAPI ' + (spec.openapi || '')));
    if (info.description) add(header, el('p', 'description', info.description));
    var raw = el('a', 'raw', 'The JSON document');
    raw.href = body.dataset.document;
    add(header, raw);
    if (spec.servers && spec.servers.length) {
      add(header, el('div', 'servers', 'Servers: ' + spec.servers.map(function (s) { return s.url; }).join(', ')));
    }
    var filter = el('input', 'filter');
    filter.type = 'search';
    filter.placeholder = 'Find an operation by path, method or name';
    filter.setAttribute('aria-label', 'Find an operation');
    add(header, filter);
    add(root, header);

    var groups = {};
    var order = [];
    Object.keys(spec.paths || {}).forEach(function (path) {
      var item = spec.paths[path] || {};
      ['get', 'put', 'post', 'delete', 'options', 'head', 'patch', 'trace', 'query'].forEach(function (method) {
        var operation = item[method];
        if (!operation) return;
        var group = groupOf(path, operation);
        if (!groups[group]) { groups[group] = []; order.push(group); }
        groups[group].push(operationView(path, method, operation));
      });
    });
    var main = el('main');
    order.forEach(function (group) {
      var section = el('section', 'group');
      add(section, el('h2', null, group));
      groups[group].forEach(function (operation) { add(section, operation); });
      add(main, section);
    });
    var schemas = (spec.components && spec.components.schemas) || {};
    var names = Object.keys(schemas);
    if (names.length) {
      var section = el('section', 'group schemas');
      add(section, el('h2', null, 'Schemas'));
      names.forEach(function (name) {
        var box = el('details', 'component');
        box.id = 'schema-' + name;
        add(box, add(el('summary'), el('code', null, name), el('span', 'type', typeText(schemas[name]))));
        add(box, schemaView(schemas[name], 0, [name]));
        add(section, box);
      });
      add(main, section);
    }
    add(root, main);

    filter.addEventListener('input', function () {
      var words = filter.value.toLowerCase().split(/\s+/).filter(function (w) { return w; });
      Array.prototype.forEach.call(root.querySelectorAll('.operation'), function (operation) {
        var text = operation.dataset.search;
        operation.hidden = !words.every(function (word) { return text.indexOf(word) >= 0; });
      });
      Array.prototype.forEach.call(root.querySelectorAll('section.group:not(.schemas)'), function (section) {
        section.hidden = !section.querySelector('.operation:not([hidden])');
      });
    });

    if (location.hash) {
      var target = document.getElementById(decodeURIComponent(location.hash.slice(1)));
      if (target && target.tagName === 'DETAILS') { target.open = true; target.scrollIntoView(); }
    }
  }

  fetch(body.dataset.document, { headers: { accept: 'application/json' }, credentials: 'same-origin' })
    .then(function (response) {
      if (!response.ok) throw new Error('The document gave the status ' + response.status + '.');
      return response.json();
    })
    .then(function (data) { spec = data; render(); })
    .catch(function (error) {
      root.textContent = '';
      add(root, el('p', 'error', 'The page cannot show the document. ' + error.message));
    });
})();
''';

  /// The stylesheet of the viewer. It follows the light or dark scheme of the browser.
  static const styles = r'''
:root { color-scheme: light dark; --fg: #1d2330; --muted: #5d6677; --line: #d9dde5; --bg: #ffffff;
  --panel: #f5f7fa; --accent: #2f5fd0; --get: #1f7a4d; --post: #2f5fd0; --put: #8a5a00; --patch: #6b4bb8;
  --delete: #b3261e; --other: #5d6677; }
@media (prefers-color-scheme: dark) {
  :root { --fg: #e6e9ef; --muted: #a3abbb; --line: #343a46; --bg: #15181e; --panel: #1d2129; --accent: #8fb0ff;
    --get: #5cc493; --post: #8fb0ff; --put: #e0b45c; --patch: #b9a2f0; --delete: #f08a84; --other: #a3abbb; }
}
* { box-sizing: border-box; }
body { margin: 0; background: var(--bg); color: var(--fg);
  font: 15px/1.5 system-ui, -apple-system, "Segoe UI", Roboto, sans-serif; }
#viewer { max-width: 1100px; margin: 0 auto; padding: 24px 20px 64px; }
header h1 { margin: 0 0 4px; font-size: 26px; }
.version, .servers, .operation-id, .headers, .rules, .security { color: var(--muted); font-size: 13px; }
a { color: var(--accent); }
.raw { font-size: 13px; }
.filter { display: block; width: 100%; margin: 16px 0 8px; padding: 8px 12px; font: inherit;
  border: 1px solid var(--line); border-radius: 6px; background: var(--panel); color: var(--fg); }
h2 { margin: 28px 0 8px; font-size: 18px; text-transform: none; border-bottom: 1px solid var(--line);
  padding-bottom: 4px; }
h4 { margin: 16px 0 6px; font-size: 14px; }
details.operation, details.component { border: 1px solid var(--line); border-radius: 6px; margin: 6px 0;
  background: var(--panel); }
details > summary { cursor: pointer; padding: 8px 12px; display: flex; gap: 10px; align-items: baseline;
  flex-wrap: wrap; }
.inside { padding: 4px 16px 14px; border-top: 1px solid var(--line); background: var(--bg); }
.method { font-weight: 700; font-size: 12px; min-width: 56px; color: var(--other); }
.method-get { color: var(--get); } .method-post { color: var(--post); } .method-put { color: var(--put); }
.method-patch { color: var(--patch); } .method-delete { color: var(--delete); }
code, pre { font-family: ui-monospace, SFMono-Regular, Consolas, monospace; font-size: 13px; }
.path { font-weight: 600; }
.summary { color: var(--muted); }
.deprecated, .required { font-size: 11px; border: 1px solid var(--line); border-radius: 10px; padding: 0 6px;
  margin-left: 6px; color: var(--muted); }
.deprecated { text-decoration: line-through; }
table.parameters { border-collapse: collapse; width: 100%; font-size: 13px; }
table.parameters th, table.parameters td { text-align: left; border-bottom: 1px solid var(--line);
  padding: 4px 8px 4px 0; vertical-align: top; }
.response { margin: 8px 0; padding: 6px 0; border-top: 1px dashed var(--line); }
.status { font-weight: 700; margin-right: 8px; }
.status-2 { color: var(--get); } .status-3 { color: var(--accent); } .status-4 { color: var(--put); }
.status-5 { color: var(--delete); }
.issues { margin: 4px 0; padding-left: 20px; font-size: 13px; }
.media { font-size: 12px; color: var(--muted); margin-top: 6px; }
.schema { margin-left: 4px; }
ul.properties, ol.variants { list-style: none; margin: 4px 0; padding-left: 14px;
  border-left: 2px solid var(--line); }
.property { display: flex; gap: 8px; align-items: baseline; flex-wrap: wrap; }
.property .type, summary .type { color: var(--muted); font-size: 13px; }
.label, .title { font-size: 12px; color: var(--muted); margin-top: 4px; }
.description { margin: 4px 0; }
.example { font-size: 12px; color: var(--muted); }
pre.example { background: var(--panel); padding: 8px; border-radius: 4px; overflow: auto; }
details.nested > summary { padding: 2px 0; font-size: 12px; color: var(--muted); }
.error { color: var(--delete); }
''';
}
