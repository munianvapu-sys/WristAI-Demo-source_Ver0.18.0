'use strict';

const ReplyFormatter = (() => {
  const escape = value => String(value).replace(/[&<>"']/g, character => ({
    '&':'&amp;', '<':'&lt;', '>':'&gt;', '"':'&quot;', "'":'&#39;'
  })[character]);
  const symbols = {
    alpha:'α', beta:'β', gamma:'γ', delta:'δ', epsilon:'ε', varepsilon:'ϵ', zeta:'ζ', eta:'η',
    theta:'θ', vartheta:'ϑ', iota:'ι', kappa:'κ', lambda:'λ', mu:'μ', nu:'ν', xi:'ξ', pi:'π',
    rho:'ρ', sigma:'σ', tau:'τ', upsilon:'υ', phi:'φ', varphi:'ϕ', chi:'χ', psi:'ψ', omega:'ω',
    Gamma:'Γ', Delta:'Δ', Theta:'Θ', Lambda:'Λ', Xi:'Ξ', Pi:'Π', Sigma:'Σ', Phi:'Φ', Psi:'Ψ', Omega:'Ω',
    times:'×', cdot:'·', div:'÷', pm:'±', mp:'∓', le:'≤', leq:'≤', ge:'≥', geq:'≥', ne:'≠', neq:'≠',
    approx:'≈', equiv:'≡', propto:'∝', infty:'∞', partial:'∂', nabla:'∇', sum:'∑', prod:'∏',
    int:'∫', iint:'∬', oint:'∮', rightarrow:'→', leftarrow:'←', leftrightarrow:'↔', to:'→',
    Rightarrow:'⇒', Leftarrow:'⇐', Leftrightarrow:'⇔', uparrow:'↑', downarrow:'↓', mapsto:'↦',
    in:'∈', notin:'∉', subset:'⊂', subseteq:'⊆', supset:'⊃', cup:'∪', cap:'∩', forall:'∀', exists:'∃',
    emptyset:'∅', angle:'∠', degree:'°', circ:'°', ell:'ℓ', hbar:'ℏ', angstrom:'Å', ohm:'Ω', micro:'μ', ldots:'…', cdots:'⋯',
    langle:'⟨', rangle:'⟩', lvert:'|', rvert:'|', vert:'|', Vert:'‖', quad:'  ', qquad:'   ',
    sin:'sin', cos:'cos', tan:'tan', log:'log', ln:'ln', exp:'exp', lim:'lim'
  };

  function chemistry(source) {
    return source.replaceAll('<=>', '⇌').replaceAll('<->', '↔').replaceAll('->', '→').replaceAll('<-', '←')
      .replace(/([\p{L}\])])(\d+)/gu, (_, element, digits) => element + digits.replace(/\d/g, digit => '₀₁₂₃₄₅₆₇₈₉'[digit]));
  }

  function mathML(source, display = false) {
    if (!source.trim() || source.length > 1000) return '';
    const chars = Array.from(source);
    let at = 0;
    const invalid = () => { throw new Error('Unsupported math'); };
    function skipSpace() {
      while (at < chars.length && /\s/.test(chars[at])) at++;
    }
    function token(value) {
      if (!value.trim()) return '<mspace width=".22em"></mspace>';
      const name = /^\d+$/u.test(value) ? 'mn' : /^\p{L}+$/u.test(value) ? 'mi' : 'mo';
      return '<' + name + '>' + escape(value) + '</' + name + '>';
    }
    function groupSource() {
      skipSpace();
      if (chars[at++] !== '{') invalid();
      const start = at;
      let nesting = 1;
      while (at < chars.length) {
        const character = chars[at++];
        if (character === '{') nesting++;
        if (character === '}' && --nesting === 0) return chars.slice(start, at - 1).join('');
      }
      invalid();
    }
    function argument(depth) {
      skipSpace();
      return atom(depth + 1);
    }
    function command(depth) {
      const start = at;
      while (at < chars.length && /[a-z]/i.test(chars[at])) at++;
      const name = chars.slice(start, at).join('');
      if (!name) {
        const character = chars[at++];
        if (!character || !'{ }_#$%\\,;:!|'.includes(character)) invalid();
        return character === '!' ? '<mrow></mrow>' : token(',;: '.includes(character) ? ' ' : character);
      }
      if (Object.hasOwn(symbols, name)) return token(symbols[name]);
      if (['frac','dfrac','tfrac'].includes(name)) {
        return '<mfrac>' + argument(depth) + argument(depth) + '</mfrac>';
      }
      if (name === 'sqrt') {
        skipSpace();
        if (chars[at] !== '[') return '<msqrt>' + argument(depth) + '</msqrt>';
        at++;
        const degree = row(']', depth + 1);
        return '<mroot>' + argument(depth) + degree + '</mroot>';
      }
      if (['text','operatorname','ce'].includes(name)) {
        const value = groupSource();
        return '<mtext>' + escape(name === 'ce' ? chemistry(value) : value) + '</mtext>';
      }
      if (['mathrm','mathbf','mathit','mathsf'].includes(name)) return argument(depth);
      if (['left','right','big','Big','bigl','bigr','Bigl','Bigr'].includes(name)) {
        if (chars[at] === '.') { at++; return '<mrow></mrow>'; }
        return argument(depth);
      }
      invalid();
    }
    function atom(depth) {
      if (depth >= 16) invalid();
      const character = chars[at++];
      if (!character || '}_^'.includes(character)) invalid();
      if (character === '{') return row('}', depth + 1);
      if (character === '\\') return command(depth);
      return token(character === '-' ? '−' : character);
    }
    function row(closing, depth) {
      if (depth >= 16) invalid();
      let result = '';
      while (at < chars.length && chars[at] !== closing) {
        if (/\s/.test(chars[at])) { skipSpace(); result += token(' '); continue; }
        const base = atom(depth);
        let upper, lower;
        while (at < chars.length) {
          const beforeSpace = at;
          skipSpace();
          if (chars[at] === '_' && !lower) { at++; lower = argument(depth); }
          else if (chars[at] === '^' && !upper) { at++; upper = argument(depth); }
          else { at = beforeSpace; break; }
        }
        if (lower && upper) result += '<msubsup>' + base + lower + upper + '</msubsup>';
        else if (lower) result += '<msub>' + base + lower + '</msub>';
        else if (upper) result += '<msup>' + base + upper + '</msup>';
        else result += base;
      }
      if (closing && chars[at++] !== closing) invalid();
      return '<mrow>' + result + '</mrow>';
    }
    try {
      return '<math' + (display ? ' display="block"' : '') + '>' + row(null, 0) + '</math>';
    } catch {
      return '';
    }
  }

  function displayMath(lines, start) {
    const first = lines[start].trim();
    const delimiters = first.startsWith('$$') ? ['$$','$$'] : first.startsWith('\\[') ? ['\\[','\\]'] : null;
    if (!delimiters) return null;
    const [opening, closing] = delimiters;
    const body = [];
    for (let index = start; index < lines.length; index++) {
      let line = lines[index].trim();
      if (index === start) line = line.slice(opening.length);
      if (line.endsWith(closing)) {
        const source = [...body, line.slice(0, -closing.length)].join(' ').trim();
        return source ? {source, end:index} : null;
      }
      if (index > start && !line) return null;
      body.push(line);
    }
    return null;
  }

  function cells(line) {
    // Pipes inside escaped text or matched code spans belong to that cell.
    const tokens = /(`+).*?\1|(?<!\\)\|/g;
    const parts = [];
    let offset = 0;
    for (const match of line.matchAll(tokens)) {
      if (match[1]) continue;
      parts.push(line.slice(offset, match.index).trim());
      offset = match.index + 1;
    }
    if (!parts.length) return null;
    parts.push(line.slice(offset).trim());
    if (!parts[0]) parts.shift();
    if (!parts.at(-1)) parts.pop();
    return parts.length > 1 ? parts : null;
  }

  function inline(source, depth = 0) {
    if (depth > 6) return escape(source);
    const tokens = /(`+)(.*?)\1|\\\((.+?)\\\)|(?<![\\$])\$(?![$\s])([^$\n]+?)(?<![\s\\])\$(?![$\d])|(!?)\[([^\]\n]+)\]\(([^)\s]+)\)|(\*\*\*|___|\*\*|__|~~|\*|(?<!\w)_(?!\w*[\w]_))(?=\S)(.+?)(?<=\S)\8|\\([\\`*_~{}\[\]()#+\-.!$|])|\n/g;
    let offset = 0;
    let result = '';
    for (const match of source.matchAll(tokens)) {
      result += escape(source.slice(offset, match.index));
      const [full, code, literal, brackets, dollar, image, label, destination, marker, emphasized, escaped] = match;
      if (code) {
        result += '<code>' + escape(literal) + '</code>';
      } else if (brackets != null || dollar != null) {
        result += mathML(brackets ?? dollar) || escape(full);
      } else if (destination) {
        if (!image && /^https?:\/\//i.test(destination)) {
          result += '<a href="' + escape(destination) + '" target="_blank" rel="noopener noreferrer">' + escape(label) + '</a>';
        } else {
          result += escape(label);
        }
      } else if (marker) {
        const body = inline(emphasized, depth + 1);
        const tag = marker === '~~' ? 'del' : marker.length === 1 ? 'em' : 'strong';
        result += '<' + tag + '>' + (marker.length === 3 ? '<em>' + body + '</em>' : body) + '</' + tag + '>';
      } else {
        result += escaped ? escape(escaped) : '<br>';
      }
      offset = match.index + full.length;
    }
    return result + escape(source.slice(offset));
  }

  function render(source) {
    const lines = source.replace(/\r\n?/g, '\n').split('\n');
    const output = [];
    let paragraphs = [];
    function flush() {
      if (!paragraphs.length) return;
      output.push('<p>' + inline(paragraphs.join('\n')) + '</p>');
      paragraphs = [];
    }
    for (let at = 0; at < lines.length; at++) {
      const line = lines[at];
      const trimmed = line.trim();
      const fence = /^ {0,3}(~{3,}|`{3,})[ \t]*(.*)$/.exec(line);
      const display = displayMath(lines, at);
      const heading = /^ {0,3}(#{1,6})[ \t]+(.+?)(?:[ \t]+#+)?$/.exec(line);
      const item = /^\s*([-+*]|\d{1,9}[.)])[ \t]+(.+)$/.exec(line);
      const headers = cells(line);
      const tableDivider = cells(lines[at + 1] ?? '');
      if (!trimmed) {
        flush();
      } else if (fence) {
        flush();
        const marker = fence[1];
        const language = fence[2].trim().split(/\s/)[0];
        const code = [];
        at++;
        while (at < lines.length) {
          const end = lines[at].trim();
          if (end.startsWith(marker) && [...end].every(character => character === marker[0])) break;
          code.push(lines[at++]);
        }
        output.push('<div class="reply-code">' + (language ? '<small>' + escape(language) + '</small>' : '')
          + '<pre><code>' + escape(code.join('\n')) + '</code></pre></div>');
      } else if (display) {
        flush();
        at = display.end;
        output.push('<div class="reply-equation">' + (mathML(display.source, true) || '<code>' + escape(display.source) + '</code>') + '</div>');
      } else if (heading) {
        flush();
        const tag = heading[1].length < 3 ? 'h3' : 'h4';
        output.push('<' + tag + '>' + inline(heading[2]) + '</' + tag + '>');
      } else if (/^ {0,3}(?:(?:-[ \t]*){3,}|(?:\*[ \t]*){3,}|(?:_[ \t]*){3,})$/.test(line)) {
        flush();
        output.push('<hr>');
      } else if (item) {
        flush();
        const task = /^\[([ xX])\] (.*)$/.exec(item[2]);
        const marker = task ? task[1] === ' ' ? '☐' : '☑' : /^\d/.test(item[1]) ? item[1] : '•';
        output.push('<div class="reply-item"><span>' + escape(marker) + '</span><span>' + inline(task ? task[2] : item[2]) + '</span></div>');
      } else if (trimmed.startsWith('>')) {
        flush();
        const quote = [trimmed.slice(1).trim()];
        while (lines[at + 1]?.trim().startsWith('>')) quote.push(lines[++at].trim().slice(1).trim());
        output.push('<blockquote>' + inline(quote.join('\n')) + '</blockquote>');
      } else if (headers && tableDivider?.length === headers.length && tableDivider.every(cell => /^:?-{3,}:?$/.test(cell))) {
        flush();
        at++;
        let row = cells(lines[at + 1] ?? '');
        const rows = [];
        while (row?.length === headers.length) {
          rows.push('<dl>' + row.map((value, index) => '<dt>' + inline(headers[index]) + '</dt><dd>' + inline(value) + '</dd>').join('') + '</dl>');
          at++;
          row = cells(lines[at + 1] ?? '');
        }
        output.push(rows.length ? rows.join('') : '<p>' + headers.map(value => inline(value)).join(' · ') + '</p>');
      } else {
        paragraphs.push(line);
      }
    }
    flush();
    return output.join('');
  }

  return {render};
})();
