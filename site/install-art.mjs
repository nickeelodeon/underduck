// The adjacent instructions describe each diagram for screen readers.
const icon = '<img src="icon.svg" alt="" width="36" height="36">'
const windowBar = '<span class="traffic"><i></i><i></i><i></i></span>'
const diagrams = {
  move: `<div class="transfer">
    <span>${icon}Underduck</span>
    <svg viewBox="0 0 48 24" fill="none" stroke="currentColor" stroke-width="3" stroke-linecap="round" stroke-linejoin="round">
      <path d="M3 12h30" stroke-dasharray="3 6"/><path d="m34 4 9 8-9 8"/>
    </svg>
    <span><svg viewBox="0 0 72 72">
      <path fill="#2683d9" d="M3 16q0-6 6-6h17l7 7h30q6 0 6 6v33q0 6-6 6H9q-6 0-6-6Z"/>
      <rect x="7" y="20" width="58" height="29" rx="3" fill="#d7f2ff"/>
      <rect x="3" y="23" width="66" height="40" rx="6" fill="#62c2ff"/>
      <path d="m31 32 13 22m-3-22L28 54m-4-7h24" stroke="#2071bc" stroke-width="4" stroke-linecap="round"/>
    </svg>Applications</span>
  </div>`,
  blocked: `<div class="mac-window alert-box">${icon}<strong>Underduck blocked</strong><span class="mac-action">Done</span></div>`,
  security: `<div class="mac-window">
    <div class="mac-title">${windowBar}Privacy &amp; Security</div>
    <strong>Security</strong>
    <div class="mac-row">Underduck<span class="mac-action">Open Anyway</span></div>
  </div>`,
  audio: `<div class="mac-window">
    <div class="mac-title">${windowBar}Audio access</div>
    <div class="mac-row">${icon}Underduck<span class="mac-toggle"></span></div>
  </div>`,
  mixer: `<div class="mini-mixer">
    <div class="mini-bar"><span>Underduck</span>${icon}</div>
    <div class="mac-window"><div class="mini-level"><span>♫</span><p>Music<strong>60%</strong></p><i></i></div></div>
  </div>`,
}
export const installArt = Object.fromEntries(Object.entries(diagrams).map(([name, content]) =>
  [name, `<div class="install-art" aria-hidden="true">${content}</div>`]))
