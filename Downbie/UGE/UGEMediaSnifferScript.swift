import Foundation

enum UGEMediaSnifferScript {
    static let handlerName = "downbieMediaSniffer"

    static let javascript: String = """
    (function() {
        if (window.__downbieSnifferInstalled) return;
        window.__downbieSnifferInstalled = true;

        const reported = new Set();

        function getPageTitle() {
            try {
                const og = document.querySelector('meta[property="og:title"], meta[name="twitter:title"]');
                const ogContent = og && og.getAttribute('content') ? og.getAttribute('content').trim() : '';
                if (ogContent) return ogContent;
                const h1 = document.querySelector('h1');
                const h1Text = h1 && h1.textContent ? h1.textContent.trim() : '';
                if (h1Text) return h1Text;
                return (document.title || '').trim();
            } catch (e) {
                return '';
            }
        }

        function report(rawUrl, source, mime, title) {
            try {
                if (!rawUrl || typeof rawUrl !== 'string') return;
                if (rawUrl.startsWith('blob:') || rawUrl.startsWith('data:')) return;
                const resolved = new URL(rawUrl, window.location.href).href;
                if (!resolved.startsWith('http://') && !resolved.startsWith('https://')) return;
                if (reported.has(resolved)) return;

                const lower = resolved.toLowerCase();
                // Skip Meta static resource assets (e.g. Threads/IG/FB UI placeholder videos)
                if (lower.includes('/rsrc.php/')) return;
                const lowerMime = (mime || '').toLowerCase();
                const isDirectMedia =
                    lower.includes('.m3u8') ||
                    lower.includes('.mpd') ||
                    lower.includes('.mp4') ||
                    lower.includes('.m4v') ||
                    lower.includes('.webm') ||
                    lower.includes('.mov') ||
                    lower.includes('.mp3') ||
                    lower.includes('.m4a') ||
                    lower.includes('.vtt') ||
                    lower.includes('.srt') ||
                    lowerMime.includes('mpegurl') ||
                    lowerMime.includes('dash+xml') ||
                    lowerMime.startsWith('video/') ||
                    lowerMime.startsWith('audio/');

                const isEmbeddedVideo =
                    lower.includes('youtube.com/embed/') ||
                    lower.includes('youtube-nocookie.com/embed/') ||
                    lower.includes('youtube.com/shorts/') ||
                    lower.includes('player.vimeo.com/video/') ||
                    lower.includes('player.bilibili.com/') ||
                    lower.includes('dailymotion.com/embed/video/') ||
                    lower.includes('player.twitch.tv/') ||
                    lower.includes('loom.com/embed/') ||
                    lower.includes('wistia.net/embed/') ||
                    lower.includes('streamable.com/e/');

                if (!isDirectMedia && !isEmbeddedVideo) return;
                reported.add(resolved);

                const effectiveTitle = (title && title.trim()) ? title.trim() : getPageTitle();

                window.webkit.messageHandlers.\(handlerName).postMessage({
                    url: resolved,
                    source: source || 'dom',
                    mime: mime || '',
                    title: effectiveTitle
                });
            } catch (e) {}
        }

        // 1. Hook fetch()
        const origFetch = window.fetch;
        if (origFetch) {
            window.fetch = function(input, init) {
                const reqUrl = (typeof input === 'string') ? input : (input && input.url ? input.url : '');
                report(reqUrl, 'fetch', '');
                return origFetch.apply(this, arguments).then(function(response) {
                    try {
                        const ct = response.headers ? (response.headers.get('content-type') || '') : '';
                        report(response.url || reqUrl, 'fetch', ct);
                    } catch (e) {}
                    return response;
                });
            };
        }

        // 2. Hook XMLHttpRequest
        const origOpen = XMLHttpRequest.prototype.open;
        XMLHttpRequest.prototype.open = function(method, url) {
            this.__downbieUrl = url;
            report(url, 'xhr', '');
            this.addEventListener('readystatechange', function() {
                if (this.readyState === 2) {
                    try {
                        const ct = this.getResponseHeader('content-type') || '';
                        report(this.responseURL || this.__downbieUrl, 'xhr', ct);
                    } catch (e) {}
                }
            });
            return origOpen.apply(this, arguments);
        };

        // 3. Scan video/audio/source and embedded video iframe elements
        function scanMediaElements() {
            document.querySelectorAll('video, audio, source').forEach(function(el) {
                const title = el.getAttribute('title') || el.getAttribute('aria-label') || '';
                if (el.currentSrc) report(el.currentSrc, 'dom', el.type || '', title);
                if (el.src) report(el.src, 'dom', el.type || '', title);
            });
            document.querySelectorAll('iframe').forEach(function(el) {
                const src = el.getAttribute('src') || el.getAttribute('data-src') || '';
                const title = el.getAttribute('title') || el.getAttribute('aria-label') || '';
                if (src) report(src, 'iframe', '', title);
            });
        }

        window.__downbieScanMedia = scanMediaElements;

        document.addEventListener('play', function(e) {
            const t = e.target;
            if (t && (t.currentSrc || t.src)) {
                report(t.currentSrc || t.src, 'play', '', t.getAttribute ? (t.getAttribute('title') || '') : '');
            }
            scanMediaElements();
        }, true);

        let scanThrottleMs = 200;
        let scanTimer = null;
        function scheduleScanMedia() {
            if (scanTimer !== null) return;
            scanTimer = setTimeout(function() {
                scanTimer = null;
                scanMediaElements();
            }, scanThrottleMs);
        }

        const observer = new MutationObserver(function() {
            scheduleScanMedia();
        });

        function startObserving() {
            scanMediaElements();
            if (document.documentElement) {
                observer.observe(document.documentElement, {
                    childList: true,
                    subtree: true,
                    attributes: true,
                    attributeFilter: ['src', 'data-src']
                });
            }
        }

        if (document.readyState === 'loading') {
            window.addEventListener('DOMContentLoaded', startObserving);
        } else {
            startObserving();
        }
        window.addEventListener('load', scanMediaElements);
    })();
    """

    static func muteControllerScript(initiallyMuted: Bool) -> String {
        """
        (function() {
            if (window.__downbieMuteInstalled) return;
            window.__downbieMuteInstalled = true;
            window.__downbieMuted = \(initiallyMuted ? "true" : "false");

            function applyMuteToElement(el) {
                if (!el) return;
                try {
                    if (window.__downbieMuted) {
                        if (!el.muted) el.muted = true;
                    } else {
                        if (el.muted) el.muted = false;
                    }
                } catch (e) {}
            }

            function applyMuteAll() {
                document.querySelectorAll('video, audio').forEach(applyMuteToElement);
            }

            function propagateToFrames(muted) {
                document.querySelectorAll('iframe').forEach(function(frame) {
                    try {
                        if (frame.contentWindow) {
                            frame.contentWindow.postMessage({ type: '__downbieSetMuted', muted: muted }, '*');
                        }
                    } catch (e) {}
                });
            }

            window.__downbieSetMuted = function(muted) {
                window.__downbieMuted = !!muted;
                applyMuteAll();
                propagateToFrames(window.__downbieMuted);
            };

            window.addEventListener('message', function(e) {
                if (e.data && e.data.type === '__downbieSetMuted') {
                    window.__downbieSetMuted(e.data.muted);
                }
            });

            ['play', 'playing', 'loadedmetadata', 'volumechange'].forEach(function(evt) {
                document.addEventListener(evt, function(e) {
                    if (window.__downbieMuted && e.target && (e.target.tagName === 'VIDEO' || e.target.tagName === 'AUDIO')) {
                        applyMuteToElement(e.target);
                    }
                }, true);
            });

            const muteThrottleMs = 200;
            let muteTimer = null;
            function scheduleMuteAll() {
                if (!window.__downbieMuted || muteTimer !== null) return;
                muteTimer = setTimeout(function() {
                    muteTimer = null;
                    if (window.__downbieMuted) applyMuteAll();
                }, muteThrottleMs);
            }

            const muteObserver = new MutationObserver(function() {
                if (window.__downbieMuted) {
                    scheduleMuteAll();
                }
            });

            function startMuteObserving() {
                if (window.__downbieMuted) applyMuteAll();
                if (document.documentElement) {
                    muteObserver.observe(document.documentElement, { childList: true, subtree: true });
                }
            }

            if (document.readyState === 'loading') {
                window.addEventListener('DOMContentLoaded', startMuteObserving);
            } else {
                startMuteObserving();
            }
        })();
        """
    }
}
