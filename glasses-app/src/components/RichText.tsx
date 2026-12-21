import {BackgroundStyle, StaticContainer, TextColor, TextStyle, TextView} from '@wearables-ui-toolkit/mrbd';
import type {ReactNode} from 'react';

/**
 * Claude's answers, rendered cleanly for a heads-up display.
 *
 * A small, safe Markdown subset (no HTML is ever injected): paragraphs,
 * **bold**, *italic*, `inline code` (accent-colored), bullet and numbered lists, headings
 * (shown as emphasized lines), and fenced code blocks. It is streaming-safe:
 * an unfinished ``` fence renders as code while the rest arrives.
 */

type Block =
  | {kind: 'p'; text: string}
  | {kind: 'h'; text: string}
  | {kind: 'ul' | 'ol'; items: string[]}
  | {kind: 'code'; lang: string; code: string};

export function parseBlocks(source: string): Block[] {
  const lines = source.replace(/\r\n?/g, '\n').split('\n');
  const blocks: Block[] = [];
  let para: string[] = [];
  const flush = () => {
    if (para.length) blocks.push({kind: 'p', text: para.join('\n')});
    para = [];
  };
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i]!;
    const fence = line.match(/^\s*```\s*([\w+-]*)\s*$/);
    if (fence) {
      flush();
      const code: string[] = [];
      i++;
      while (i < lines.length && !/^\s*```\s*$/.test(lines[i]!)) code.push(lines[i++]!);
      blocks.push({kind: 'code', lang: fence[1] ?? '', code: code.join('\n').replace(/\s+$/, '')});
      continue;
    }
    const bullet = line.match(/^\s*[-*•]\s+(.*)$/);
    const numbered = line.match(/^\s*\d+[.)]\s+(.*)$/);
    if (bullet || numbered) {
      flush();
      const kind = bullet ? 'ul' : 'ol';
      const last = blocks[blocks.length - 1];
      const item = (bullet ?? numbered)![1]!;
      if (last && last.kind === kind) last.items.push(item);
      else blocks.push({kind, items: [item]});
      continue;
    }
    const heading = line.match(/^\s*#{1,6}\s+(.*)$/);
    if (heading) {
      flush();
      blocks.push({kind: 'h', text: heading[1]!});
      continue;
    }
    if (!line.trim()) {
      flush();
      continue;
    }
    para.push(line);
  }
  flush();
  return blocks;
}

/** Inline spans: `code`, **bold**, *italic* / _italic_. */
export function renderInline(text: string): ReactNode[] {
  const out: ReactNode[] = [];
  const pattern = /(`[^`\n]+`|\*\*[^*\n]+\*\*|__[^_\n]+__|\*[^*\n]+\*|_[^_\n]+_)/g;
  let last = 0;
  let key = 0;
  for (const m of text.matchAll(pattern)) {
    const at = m.index ?? 0;
    if (at > last) out.push(text.slice(last, at));
    const tok = m[0];
    if (tok.startsWith('`')) out.push(<code key={key++} className="md-inline-code">{tok.slice(1, -1)}</code>);
    else if (tok.startsWith('**') || tok.startsWith('__')) out.push(<strong key={key++}>{tok.slice(2, -2)}</strong>);
    else out.push(<em key={key++}>{tok.slice(1, -1)}</em>);
    last = at + tok.length;
  }
  if (last < text.length) out.push(text.slice(last));
  return out;
}

export function CodeBlock({code, lang}: {code: string; lang?: string}) {
  return (
    <StaticContainer
      width="100%"
      backgroundStyle={BackgroundStyle.SECONDARY}
      role="group"
      aria-label={lang ? `${lang} code` : 'Code'}>
      <div className="md-code">
      {lang && (
        <TextView as="span" textStyle={TextStyle.META3} textColor={TextColor.SECONDARY} className="md-code-lang">
          {lang}
        </TextView>
      )}
      <TextView as="div" textStyle={TextStyle.META1} className="md-code-text">
        {code || ' '}
      </TextView>
      </div>
    </StaticContainer>
  );
}

export function RichText({text}: {text: string}) {
  const blocks = parseBlocks(text);
  return (
    <div className="md">
      {blocks.map((b, i) => {
        switch (b.kind) {
          case 'p':
            return (
              <TextView key={i} as="p" textStyle={TextStyle.BODY2} className="md-p">
                {renderInline(b.text)}
              </TextView>
            );
          case 'h':
            return (
              <TextView key={i} as="p" textStyle={TextStyle.BODY2_EMPHASIZED}>
                {renderInline(b.text)}
              </TextView>
            );
          case 'ul':
          case 'ol': {
            const List = b.kind;
            return (
              <List key={i} className={`md-list md-${b.kind}`}>
                {b.items.map((item, j) => (
                  <li key={j}>
                    <TextView as="span" textStyle={TextStyle.BODY2}>
                      {renderInline(item)}
                    </TextView>
                  </li>
                ))}
              </List>
            );
          }
          case 'code':
            return <CodeBlock key={i} code={b.code} lang={b.lang} />;
        }
      })}
    </div>
  );
}
