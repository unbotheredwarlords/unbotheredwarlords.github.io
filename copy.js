// The macros page's Copy buttons. Nothing is read, stored or sent.
document.addEventListener("click", async (event) => {
  const button = event.target.closest(".mac-copy");
  if (!button) return;
  const row = button.closest(".mac");
  const code = row.querySelector("code");
  const name = row.querySelector("h3").textContent;
  let said = "Copied";
  let aloud = `${name} copied.`;
  try {
    await navigator.clipboard.writeText(code.textContent);
  } catch {
    // The browser said no: open the text with all of it selected, ready to copy.
    row.querySelector("details").open = true;
    getSelection().selectAllChildren(code);
    said = "Now copy it";
    aloud = `${name} is selected. Copy it now.`;
  }
  // Each copy replaces the last, so only the newest button says so, until the next press.
  for (const old of document.querySelectorAll(".mac-copy.done")) {
    old.textContent = "Copy";
    old.classList.remove("done");
  }
  button.textContent = said;
  button.classList.add("done");
  // Read out by a screen reader. Emptied first, so a second press on the same macro is said again.
  const status = document.querySelector(".mac-said");
  status.textContent = "";
  setTimeout(() => { status.textContent = aloud; }, 50);
});
