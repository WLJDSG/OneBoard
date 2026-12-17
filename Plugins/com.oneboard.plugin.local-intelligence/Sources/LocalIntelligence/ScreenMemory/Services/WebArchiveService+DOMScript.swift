import Foundation

extension WebArchiveService {
    // MARK: - 内嵌去噪与 DOM-to-Markdown 脚本（Readability/Defuddle 风格评分 + 元数据提取）

    static let extractionScript: String = #"""
    (function() {
        const doc = document;
        const removeSelectors = [
            'script', 'style', 'noscript', 'iframe', 'canvas', 'template',
            'nav', 'footer', 'aside', 'form[role="search"]',
            '.advertisement', '.ad-container', '.ads', '.ad-wrapper', '.sponsored',
            '.sidebar', '.side-bar', '.comment', '.comments', '#comments', '.comment-list',
            '.recommend', '.recommended', '.related-posts', '.related-articles',
            '.share-bar', '.social-share', '.toc-sidebar', '.cookie-banner', '.cookie-notice',
            '.newsletter-signup', '.subscribe-box', '.popup', '.modal',
            '.hljs-ln-numbers', '.line-numbers-rows', '.code-copy', '.copy-button', '.copy-code-button',
            '[aria-hidden="true"]'
        ];

        const positivePattern = /(article|content|post|entry|markdown|prose|rich_media|story|body|doc-content|main-content)/i;
        const negativePattern = /(comment|sidebar|nav|footer|header|menu|promo|banner|share|related|recommend|modal|cookie|popup|widget|breadcrumb|toolbar|copyright|disclaimer|author-card|subscribe|newsletter)/i;

        function getMeta(selectors) {
            for (const sel of selectors) {
                const el = doc.querySelector(sel);
                if (!el) continue;
                const val = (el.getAttribute('content') || el.getAttribute('datetime') || el.innerText || el.textContent || '').trim();
                if (val) return val;
            }
            return '';
        }

        const rawTitle = (
            getMeta(['meta[property="og:title"]', 'meta[name="twitter:title"]']) ||
            (doc.querySelector('h1')?.innerText || '').trim() ||
            (doc.title || '').trim()
        ).replace(/\s+/g, ' ').trim();

        const author = getMeta([
            'meta[name="author"]',
            'meta[property="article:author"]',
            'meta[name="twitter:creator"]',
            '[rel="author"]',
            '.author-name',
            '.byline'
        ]).replace(/\s+/g, ' ').slice(0, 120);

        const publishedAt = getMeta([
            'meta[property="article:published_time"]',
            'meta[name="publishdate"]',
            'meta[name="date"]',
            'time[datetime]'
        ]).slice(0, 64);

        const excerpt = getMeta([
            'meta[property="og:description"]',
            'meta[name="description"]',
            'meta[name="twitter:description"]'
        ]).replace(/\s+/g, ' ').slice(0, 320);

        const prioritySelectors = [
            '#js_content',
            '.rich_media_content',
            '.Post-RichText',
            '.markdown-body',
            '.prose',
            'article',
            '[role="main"]',
            'main',
            '.post-content',
            '.article-content',
            '.article-body',
            '.entry-content',
            '.doc-content'
        ];

        function linkDensity(el) {
            const textLen = (el.innerText || el.textContent || '').trim().length;
            if (textLen === 0) return 1;
            let linkLen = 0;
            el.querySelectorAll('a').forEach(a => {
                linkLen += (a.innerText || a.textContent || '').trim().length;
            });
            return linkLen / textLen;
        }

        function scoreCandidate(el) {
            const text = (el.innerText || el.textContent || '').trim();
            const textLen = text.length;
            if (textLen < 80) return 0;

            const density = linkDensity(el);
            if (density > 0.55) return 0;

            const pCount = el.querySelectorAll('p').length;
            const codeCount = el.querySelectorAll('pre').length;
            const headingCount = el.querySelectorAll('h1, h2, h3').length;
            const commaCount = (text.match(/[,，。.;；]/g) || []).length;

            let score = Math.min(textLen, 18000) * (1 - density * 0.85);
            score += pCount * 90 + codeCount * 140 + headingCount * 60 + Math.min(commaCount, 200) * 12;

            const hint = ((el.className || '') + ' ' + (el.id || '')).toString();
            if (positivePattern.test(hint)) score *= 1.35;
            if (negativePattern.test(hint)) score *= 0.35;
            return score;
        }

        let root = null;
        for (const sel of prioritySelectors) {
            const els = Array.from(doc.querySelectorAll(sel));
            let bestPriority = null;
            let bestPriorityScore = 0;
            for (const el of els) {
                const len = (el.innerText || '').trim().length;
                if (len > 80) {
                    const sc = scoreCandidate(el);
                    if (sc > bestPriorityScore) {
                        bestPriorityScore = sc;
                        bestPriority = el;
                    }
                }
            }
            if (bestPriority) {
                root = bestPriority.cloneNode(true);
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
            const candidates = clone.querySelectorAll('article, main, section, div');
            candidates.forEach(c => {
                const sc = scoreCandidate(c);
                if (sc > bestScore) {
                    bestScore = sc;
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
            return {
                title: rawTitle,
                author: author,
                publishedAt: publishedAt,
                excerpt: excerpt,
                markdown: '',
                textLength: 0,
                images: []
            };
        }

        const images = [];
        let imgCounter = 0;

        function resolveURL(raw) {
            if (!raw) return '';
            const trimmed = raw.trim();
            if (!trimmed) return '';
            if (trimmed.startsWith('data:image/')) {
                return trimmed;
            }
            if (trimmed.startsWith('data:') || trimmed.startsWith('javascript:') || trimmed.startsWith('blob:')) {
                return '';
            }
            try {
                return new URL(trimmed, doc.baseURI || window.location.href).href;
            } catch (_) {
                return trimmed;
            }
        }

        function pickBestSrcset(srcset) {
            if (!srcset) return '';
            const parts = srcset.split(',').map(s => s.trim()).filter(Boolean);
            let bestURL = '';
            let bestWeight = -1;
            for (const part of parts) {
                const segs = part.split(/\s+/);
                const url = segs[0];
                if (!url) continue;
                let weight = 1;
                if (segs[1]) {
                    const m = segs[1].match(/^(\d+(?:\.\d+)?)(w|x)$/);
                    if (m) {
                        weight = parseFloat(m[1]) * (m[2] === 'x' ? 1000 : 1);
                    }
                }
                if (weight >= bestWeight) {
                    bestWeight = weight;
                    bestURL = url;
                }
            }
            return bestURL;
        }

        function extractImageSrc(imgNode) {
            const lazyAttrs = ['data-src', 'data-original', 'data-actualsrc', 'data-lazy-src', 'data-url'];
            for (const attr of lazyAttrs) {
                const v = resolveURL(imgNode.getAttribute(attr));
                if (v) return v;
            }
            const srcsetBest = resolveURL(pickBestSrcset(imgNode.getAttribute('srcset') || imgNode.getAttribute('data-srcset')));
            if (srcsetBest) return srcsetBest;
            return resolveURL(imgNode.getAttribute('src'));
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
            if (['script', 'style', 'noscript', 'svg', 'button', 'input', 'select', 'textarea'].includes(tag)) {
                return '';
            }

            // 保留 KaTeX / MathJax TeX 公式源码
            const texAnnotation = node.querySelector && (node.classList?.contains('katex') || node.classList?.contains('MathJax') || tag === 'math')
                ? node.querySelector('annotation[encoding="application/x-tex"]')
                : null;
            if (texAnnotation && texAnnotation.textContent) {
                const tex = texAnnotation.textContent.trim();
                if (tex) {
                    const isDisplay = node.classList?.contains('katex-display') || node.getAttribute('display') === 'block';
                    return isDisplay ? `\n$$\n${tex}\n$$\n\n` : `$${tex}$`;
                }
            }

            if (tag === 'br') return '\n';
            if (tag === 'hr') return '\n---\n\n';

            if (tag === 'picture') {
                const img = node.querySelector('img');
                const source = node.querySelector('source[srcset]');
                let src = img ? extractImageSrc(img) : '';
                if (!src && source) {
                    src = resolveURL(pickBestSrcset(source.getAttribute('srcset')));
                }
                if (!src) return '';
                imgCounter += 1;
                const placeholder = `ONEBOARD_IMG_${imgCounter}_PLACEHOLDER`;
                images.push({ placeholder, url: src });
                const alt = ((img && img.getAttribute('alt')) || '').replace(/[\[\]\n]/g, ' ').trim();
                return `\n![${alt}](${placeholder})\n`;
            }

            if (tag === 'img') {
                const w = parseInt(node.getAttribute('width') || '0', 10);
                const h = parseInt(node.getAttribute('height') || '0', 10);
                if ((w > 0 && w < 32) || (h > 0 && h < 32)) return '';
                const src = extractImageSrc(node);
                if (!src) return '';
                imgCounter += 1;
                const placeholder = `ONEBOARD_IMG_${imgCounter}_PLACEHOLDER`;
                images.push({ placeholder, url: src });
                const alt = (node.getAttribute('alt') || '').replace(/[\[\]\n]/g, ' ').trim();
                return `\n![${alt}](${placeholder})\n`;
            }

            if (tag === 'figure') {
                const captionEl = node.querySelector('figcaption');
                const cloneFig = node.cloneNode(true);
                cloneFig.querySelectorAll('figcaption').forEach(n => n.remove());
                const body = Array.from(cloneFig.childNodes).map(c => nodeToMd(c, listDepth)).join('').trim();
                const caption = captionEl ? cleanInline(captionEl.innerText || captionEl.textContent || '').trim() : '';
                if (!body && !caption) return '';
                return caption ? `\n${body}\n*${caption}*\n\n` : `\n${body}\n\n`;
            }

            if (tag === 'pre') {
                const preClone = node.cloneNode(true);
                preClone.querySelectorAll('button, .copy-button, .code-copy, .hljs-ln-numbers, .line-numbers-rows, .gutter').forEach(n => n.remove());
                const codeEl = preClone.querySelector('code');
                const target = codeEl || preClone;
                const cls = ((target.className || '') + ' ' + (preClone.className || '')).toString();
                const dataLang = target.getAttribute?.('data-lang') || preClone.getAttribute?.('data-lang') || preClone.getAttribute?.('data-language') || '';
                const langMatch = cls.match(/(?:language-|lang-)([a-zA-Z0-9_+-]+)/);
                const lang = (dataLang || (langMatch ? langMatch[1] : '')).trim();
                const codeText = (target.textContent || '').replace(/^\n+|\n+$/g, '');
                if (!codeText) return '';
                return `\n\`\`\`${lang}\n${codeText}\n\`\`\`\n\n`;
            }

            if (tag === 'code') {
                const txt = (node.textContent || '').trim();
                if (!txt) return '';
                if (txt.includes('`')) {
                    return `\`\` ${txt} \`\``;
                }
                return `\`${txt}\``;
            }

            if (tag === 'a') {
                const href = resolveURL(node.getAttribute('href'));
                const label = cleanInline(Array.from(node.childNodes).map(c => nodeToMd(c, listDepth)).join('')).trim();
                if (!href || !label || href.startsWith('data:')) return label;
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

            if (tag === 'del' || tag === 's') {
                const inner = cleanInline(Array.from(node.childNodes).map(c => nodeToMd(c, listDepth)).join('')).trim();
                return inner ? `~~${inner}~~` : '';
            }

            if (tag === 'mark') {
                const inner = cleanInline(Array.from(node.childNodes).map(c => nodeToMd(c, listDepth)).join('')).trim();
                return inner ? `==${inner}==` : '';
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

            if (tag === 'details') {
                const summary = node.querySelector('summary');
                const title = summary ? cleanInline(summary.innerText || summary.textContent || '').trim() : '';
                const cloneDet = node.cloneNode(true);
                cloneDet.querySelectorAll('summary').forEach(n => n.remove());
                const body = Array.from(cloneDet.childNodes).map(c => nodeToMd(c, listDepth)).join('').trim();
                if (!title && !body) return '';
                return title ? `\n**${title}**\n\n${body}\n\n` : `\n${body}\n\n`;
            }

            if (tag === 'dl') {
                let out = '\n';
                Array.from(node.children).forEach(child => {
                    const ct = child.tagName.toLowerCase();
                    const text = cleanInline(Array.from(child.childNodes).map(c => nodeToMd(c, listDepth)).join('')).trim();
                    if (!text) return;
                    if (ct === 'dt') out += `**${text}**\n`;
                    else if (ct === 'dd') out += `: ${text}\n\n`;
                });
                return out;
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
            if (['p', 'div', 'section', 'article', 'figcaption'].includes(tag)) {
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
            author: author,
            publishedAt: publishedAt,
            excerpt: excerpt,
            markdown: md,
            textLength: plainLen,
            images: images
        };
    })();
    """#
}
