import Foundation

extension WebArchiveService {
    // MARK: - 内嵌去噪与 DOM-to-Markdown 脚本

    static let extractionScript: String = #"""
    (function() {
        const doc = document;
        const removeSelectors = [
            'script', 'style', 'noscript', 'iframe', 'svg', 'canvas', 'template',
            'nav', 'footer', 'aside',
            '.advertisement', '.ad-container', '.ads', '.sidebar', '.comment', '.comments',
            '#comments', '.recommend', '.related-posts', '.share-bar', '.toc-sidebar',
            '[aria-hidden="true"]'
        ];

        const rawTitle = (
            (doc.querySelector('meta[property="og:title"]')?.getAttribute('content')) ||
            doc.querySelector('h1')?.innerText ||
            doc.title ||
            ''
        ).trim();

        const prioritySelectors = [
            '#js_content',
            '.Post-RichText',
            '.markdown-body',
            'article',
            '[role="main"]',
            'main',
            '.post-content',
            '.article-content',
            '.entry-content'
        ];

        let root = null;
        for (const sel of prioritySelectors) {
            const el = doc.querySelector(sel);
            if (el && el.innerText && el.innerText.trim().length > 40) {
                root = el.cloneNode(true);
                break;
            }
        }

        if (!root && doc.body) {
            const clone = doc.body.cloneNode(true);
            for (const sel of removeSelectors) {
                clone.querySelectorAll(sel).forEach(n => n.remove());
            }
            let bestEl = clone;
            let bestScore = 0;
            const candidates = clone.querySelectorAll('div, section, article');
            candidates.forEach(c => {
                const pCount = c.querySelectorAll('p').length;
                const textLen = (c.innerText || '').trim().length;
                const score = textLen + pCount * 80;
                if (score > bestScore) {
                    bestScore = score;
                    bestEl = c;
                }
            });
            root = bestEl;
        } else if (root) {
            for (const sel of removeSelectors) {
                root.querySelectorAll(sel).forEach(n => n.remove());
            }
        }

        if (!root) {
            return { title: rawTitle, markdown: '', textLength: 0, images: [] };
        }

        const images = [];
        let imgCounter = 0;

        function resolveURL(raw) {
            if (!raw) return '';
            const trimmed = raw.trim();
            if (!trimmed || trimmed.startsWith('data:')) return '';
            try {
                return new URL(trimmed, doc.baseURI || window.location.href).href;
            } catch (_) {
                return trimmed;
            }
        }

        function cleanInline(text) {
            return text.replace(/\s+/g, ' ');
        }

        function nodeToMd(node, listDepth) {
            if (!node) return '';
            if (node.nodeType === Node.TEXT_NODE) {
                return node.nodeValue || '';
            }
            if (node.nodeType !== Node.ELEMENT_NODE) {
                return '';
            }

            const tag = node.tagName.toLowerCase();
            if (['script', 'style', 'noscript', 'svg', 'button'].includes(tag)) {
                return '';
            }

            if (tag === 'br') return '\n';
            if (tag === 'hr') return '\n---\n\n';

            if (tag === 'img') {
                const w = parseInt(node.getAttribute('width') || '0', 10);
                const h = parseInt(node.getAttribute('height') || '0', 10);
                if ((w > 0 && w < 32) || (h > 0 && h < 32)) return '';
                const src = resolveURL(
                    node.getAttribute('data-src') ||
                    node.getAttribute('data-original') ||
                    node.getAttribute('data-actualsrc') ||
                    node.getAttribute('src')
                );
                if (!src) return '';
                imgCounter += 1;
                const placeholder = `ONEBOARD_IMG_${imgCounter}_PLACEHOLDER`;
                images.push({ placeholder, url: src });
                const alt = (node.getAttribute('alt') || '').replace(/[\[\]\n]/g, ' ').trim();
                return `\n![${alt}](${placeholder})\n`;
            }

            if (tag === 'pre') {
                const codeEl = node.querySelector('code');
                const target = codeEl || node;
                const cls = (target.className || '') + ' ' + (node.className || '');
                const langMatch = cls.match(/(?:language-|lang-)([a-zA-Z0-9_+-]+)/);
                const lang = langMatch ? langMatch[1] : '';
                const codeText = (target.textContent || '').replace(/\n+$/, '');
                return `\n\`\`\`${lang}\n${codeText}\n\`\`\`\n\n`;
            }

            if (tag === 'code') {
                const txt = (node.textContent || '').trim();
                return txt ? `\`${txt}\`` : '';
            }

            if (tag === 'a') {
                const href = resolveURL(node.getAttribute('href'));
                const label = cleanInline(Array.from(node.childNodes).map(c => nodeToMd(c, listDepth)).join('')).trim();
                if (!href || !label) return label;
                return `[${label}](${href})`;
            }

            if (tag === 'strong' || tag === 'b') {
                const inner = cleanInline(Array.from(node.childNodes).map(c => nodeToMd(c, listDepth)).join('')).trim();
                return inner ? `**${inner}**` : '';
            }

            if (tag === 'em' || tag === 'i') {
                const inner = cleanInline(Array.from(node.childNodes).map(c => nodeToMd(c, listDepth)).join('')).trim();
                return inner ? `*${inner}*` : '';
            }

            if (/^h[1-6]$/.test(tag)) {
                const level = parseInt(tag.slice(1), 10);
                const inner = cleanInline(Array.from(node.childNodes).map(c => nodeToMd(c, listDepth)).join('')).trim();
                if (!inner) return '';
                return `\n${'#'.repeat(level)} ${inner}\n\n`;
            }

            if (tag === 'blockquote') {
                const inner = Array.from(node.childNodes).map(c => nodeToMd(c, listDepth)).join('').trim();
                if (!inner) return '';
                const quoted = inner.split('\n').map(l => `> ${l}`).join('\n');
                return `\n${quoted}\n\n`;
            }

            if (tag === 'ul' || tag === 'ol') {
                let out = '\n';
                let idx = 1;
                Array.from(node.children).forEach(li => {
                    if (li.tagName.toLowerCase() !== 'li') return;
                    const indent = '  '.repeat(listDepth);
                    const prefix = tag === 'ol' ? `${idx}. ` : '- ';
                    idx += 1;
                    const content = Array.from(li.childNodes).map(c => nodeToMd(c, listDepth + 1)).join('').trim().replace(/\n+/g, '\n' + indent + '  ');
                    if (content) {
                        out += `${indent}${prefix}${content}\n`;
                    }
                });
                return out + '\n';
            }

            if (tag === 'table') {
                const rows = Array.from(node.querySelectorAll('tr'));
                if (rows.length === 0) return '';
                const matrix = rows.map(tr =>
                    Array.from(tr.querySelectorAll('th, td')).map(cell =>
                        cleanInline((cell.innerText || cell.textContent || '').trim()).replace(/\|/g, '\\|')
                    )
                ).filter(r => r.length > 0);
                if (matrix.length === 0) return '';
                const colCount = Math.max(...matrix.map(r => r.length));
                const padRow = r => {
                    const copy = r.slice();
                    while (copy.length < colCount) copy.push('');
                    return `| ${copy.join(' | ')} |`;
                };
                const lines = [padRow(matrix[0]), `| ${Array(colCount).fill('---').join(' | ')} |`];
                for (let i = 1; i < matrix.length; i += 1) {
                    lines.push(padRow(matrix[i]));
                }
                return `\n${lines.join('\n')}\n\n`;
            }

            const inner = Array.from(node.childNodes).map(c => nodeToMd(c, listDepth)).join('');
            if (['p', 'div', 'section', 'article', 'figure', 'figcaption'].includes(tag)) {
                const trimmed = inner.trim();
                return trimmed ? `\n${trimmed}\n\n` : '';
            }
            return inner;
        }

        let md = nodeToMd(root, 0)
            .replace(/\n{3,}/g, '\n\n')
            .trim();
        const plainLen = (root.innerText || md).replace(/\s+/g, '').length;

        return {
            title: rawTitle,
            markdown: md,
            textLength: plainLen,
            images: images
        };
    })();
    """#
}
