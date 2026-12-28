'use strict';

function bindDialog(trigger, dialog, onOpen) {
  if (typeof dialog.showModal !== 'function') return;
  trigger.hidden = false;
  trigger.setAttribute('aria-haspopup', 'dialog');
  trigger.setAttribute('aria-controls', dialog.id);
  trigger.addEventListener('click', event => {
    // Keep the native link behaviour for opening the video in another tab.
    if (trigger.href && (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey)) return;
    event.preventDefault();
    dialog.showModal();
    onOpen();
  });
  dialog.addEventListener('click', event => {
    if (event.target !== dialog) return;
    const { left, right, top, bottom } = dialog.getBoundingClientRect();
    if (event.clientX < left || event.clientX > right ||
        event.clientY < top || event.clientY > bottom) dialog.close();
  });
}
