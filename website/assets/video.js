'use strict';

const filmLink = document.querySelector('[data-film]');
const film = document.querySelector('#film');
const video = film.querySelector('video');

bindDialog(filmLink, film, () => {
  if (video.error) return;
  if (!video.hasAttribute('src')) {
    video.poster = video.dataset.poster;
    video.src = filmLink.href;
  }
  if (video.ended) video.currentTime = 0;
  video.play().catch(() => {
    // Some browsers require a second gesture on the native controls.
    if (video.error) showFallback();
  });
  // Request fullscreen during the click, before the play promise resolves.
  enterFullscreen();
});

async function enterFullscreen() {
  try {
    if (document.fullscreenEnabled && video.requestFullscreen) {
      await video.requestFullscreen();
    } else if (video.webkitEnterFullscreen) {
      video.webkitEnterFullscreen();
    } else {
      await video.webkitRequestFullscreen?.();
    }
  } catch {
    // The dialog and its native playback controls are already available.
    return;
  }
  if (!film.open || video.error) exitFullscreen();
}

function exitFullscreen() {
  if (document.fullscreenElement === video) {
    document.exitFullscreen().catch(() => {});
  } else if (document.webkitFullscreenElement === video) {
    document.webkitExitFullscreen();
  } else if (video.webkitDisplayingFullscreen) {
    video.webkitExitFullscreen();
  }
}

function showFallback() {
  exitFullscreen();
  video.hidden = true;
  film.querySelector('p').hidden = false;
}
video.addEventListener('error', showFallback);
film.addEventListener('close', () => {
  video.pause();
  exitFullscreen();
});
