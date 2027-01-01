import functools
import subprocess
import tempfile
import threading
import unittest
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from unittest.mock import patch

from downloader import VideoDownloader
from main import handle_download, handle_get_qualities
from media_core import extract_playlist, facebook_reels_url, platform_for, valid_url


class QuietHandler(SimpleHTTPRequestHandler):
    def log_message(self, *args):
        pass


class AutoLinksTests(unittest.TestCase):
    def test_host_detection_and_public_boundary(self):
        url = 'https://media.example.org/video.mp4?q=tiktok.com'
        self.assertEqual(platform_for(url), 'generic')
        self.assertFalse(VideoDownloader._is_tiktok('generic', url))
        self.assertEqual(platform_for('https://m.facebook.com/reel/42'), 'facebook')
        self.assertTrue(valid_url(url, 'generic'))
        for bad in ['file:///example.mp4', 'https://user@host.test/', 'https://abc:99999/', 'https://bad host/']:
            self.assertFalse(valid_url(bad, 'generic'))
        self.assertTrue(valid_url('https://player.vimeo.com/video/123', 'generic', hosted=True))
        for bad in [url, 'http://127.0.0.1/', 'https://vimeo.com.bad.test/', 'http://[::1]/']:
            self.assertFalse(valid_url(bad, 'generic', hosted=True))

    @patch('media_core.yt_dlp.YoutubeDL')
    def test_facebook_initial_page_canonical_links_in_order(self, factory):
        response = factory.return_value.__enter__.return_value.urlopen.return_value.__enter__.return_value
        response.read.return_value = br'''<a href="/reel/456/?x">1</a>
            {"url":"https:\/\/www.facebook.com\/reel\/123\/"}
            <a href="https://www.facebook.com/reel/456/">dup</a>
            <a href="https://evil.test/reel/111/">ignore</a>'''
        result = extract_playlist('https://m.facebook.com/Show.Reels/reels/?tracking=1')
        self.assertEqual([e['id'] for e in result['entries']], ['456', '123'])
        self.assertTrue(result['partial'])
        self.assertIsNone(facebook_reels_url('https://facebook.com.evil.org/page/reels'))
        response.read.return_value = b'<html>Login</html>'
        with self.assertRaisesRegex(ValueError, 'No public reel links'):
            extract_playlist('https://facebook.com/show/reels')

    def test_real_embedded_video_and_audio_on_loopback(self):
        ffmpeg = VideoDownloader._ffmpeg_location()
        if not ffmpeg:
            self.skipTest('requires ffmpeg')
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            subprocess.run([ffmpeg, '-v', 'error', '-f', 'lavfi', '-i', 'color=s=160x90',
                            '-f', 'lavfi', '-i', 'anullsrc', '-t', '0.4', '-c:v', 'mpeg4',
                            '-c:a', 'aac', str(root / 'clip.mp4')], check=True)
            (root / 'index.html').write_text(
                '<html><title>Episode</title><video src="/clip.mp4"></video>'
                '<video src="/second.mp4"></video></html>')
            handler = functools.partial(QuietHandler, directory=tmp)
            with ThreadingHTTPServer(('127.0.0.1', 0), handler) as server:
                threading.Thread(target=server.serve_forever, daemon=True).start()
                try:
                    url = f'http://127.0.0.1:{server.server_port}/index.html'
                    info = handle_get_qualities(dict(url=url))
                    self.assertTrue(info['success'], info)
                    for mode, ext in [('video', '.mp4'), ('audio', '.mp3')]:
                        output = root / mode
                        result = handle_download(dict(url=url, output_path=str(output), mode=mode))
                        self.assertTrue(result['success'], result)
                        file = Path(result['file'])
                        self.assertEqual(file.suffix, ext)
                        self.assertGreater(file.stat().st_size, 0)
                        self.assertEqual(list(output.iterdir()), [file])
                finally:
                    server.shutdown()
