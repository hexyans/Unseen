'use strict';

const checksum = document.querySelector('#checksum');
const showHash = document.querySelector('#show-checksum');
const hash = checksum.querySelector('code');
const statusText = checksum.querySelector('[role="status"]');

bindDialog(showHash, checksum, () => {
  statusText.textContent = '';
});

document.querySelector('#copy-hash').addEventListener('click', async () => {
  try {
    await navigator.clipboard.writeText(hash.textContent);
    statusText.textContent = '已复制';
  } catch {
    // Local files may not have clipboard access. Select the entire value.
    const text = document.createRange();
    text.selectNodeContents(hash);
    const selection = window.getSelection();
    selection.removeAllRanges();
    selection.addRange(text);
    statusText.textContent = '已选中，请手动复制';
  }
});
