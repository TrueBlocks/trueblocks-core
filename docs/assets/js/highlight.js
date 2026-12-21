import hljs from '../vendor/highlight.js/lib/core.js';

import javascript from '../vendor/highlight.js/lib/languages/javascript.js';
import json from '../vendor/highlight.js/lib/languages/json.js';
import bash from '../vendor/highlight.js/lib/languages/bash.js';
import xml from '../vendor/highlight.js/lib/languages/xml.js';
import ini from '../vendor/highlight.js/lib/languages/ini.js';
import yaml from '../vendor/highlight.js/lib/languages/yaml.js';
import markdown from '../vendor/highlight.js/lib/languages/markdown.js';

hljs.registerLanguage('javascript', javascript);
hljs.registerLanguage('json', json);
hljs.registerLanguage('bash', bash);
hljs.registerLanguage('html', xml);
hljs.registerLanguage('ini', ini);
hljs.registerLanguage('toml', ini);
hljs.registerLanguage('yaml', yaml);
hljs.registerLanguage('md', markdown);

document.addEventListener('DOMContentLoaded', () => {
  document.querySelectorAll('pre code').forEach((block) => {
    hljs.highlightElement(block);
  });
});
