// If you want to use Phoenix channels, run `mix help phx.gen.channel`
// to get started and then uncomment the line below.
// import "./user_socket.js"

// You can include dependencies in two ways.
//
// The simplest option is to put them in assets/vendor and
// import them using relative paths:
//
//     import "../vendor/some-package.js"
//
// Alternatively, you can `npm install some-package --prefix assets` and import
// them using a path starting with the package name:
//
//     import "some-package"
//
// If you have dependencies that try to import CSS, esbuild will generate a separate `app.css` file.
// To load it, simply add a second `<link>` to your `root.html.heex` file.

// Include phoenix_html to handle method=PUT/DELETE in forms and buttons.
import "phoenix_html"
// Establish Phoenix Socket and LiveView configuration.
import {Socket} from "phoenix"
import {LiveSocket} from "phoenix_live_view"
import {hooks as colocatedHooks} from "phoenix-colocated/artsy_neighbor"
import topbar from "../vendor/topbar"
// Shrinks big photos in the photo forms before they're uploaded.
import {PhotoShrink} from "./photo_shrink"

// The message list of a conversation (ConversationLive.Show). It opens
// scrolled down to the newest message. On a phone the header pushes the
// list down so far that its end, and the message box under it, start
// below the screen, and a short list doesn't scroll inside itself; so
// on opening the hook also scrolls the page, just enough to bring the
// end of the chat (the element marked data-chat-end, or the list
// itself) onto the screen (showChatEnd). It never scrolls the element
// marked data-chat-keep (a warning about the artist, or else the header
// with the other person's name) off the top of the screen: on a small
// phone that matters more than seeing the message box at once. Where
// everything fits, nothing moves. When the conversation was opened by a
// click on this site (a LiveView navigation), LiveView has already
// asked, before the hook starts, to scroll the page to the top in the
// next animation frame; so the hook scrolls once more in that frame
// too, after LiveView (frames run in the order they were asked for).
// The second time does nothing if the end is already on the screen.
// After a change it looks at what changed:
// - earlier messages added at the top ("Show earlier messages"): shows
//   them, filling most of the box, with the message that used to be
//   first still in sight near the bottom of the box, so the person
//   sees that something was added and where the earlier ones end;
// - a new message at the bottom: scrolls down to it, but only if the
//   person was already at (or near) the bottom, or the message is their
//   own (the server marks those data-mine). Someone reading older
//   messages higher up keeps their place when the other side writes.
//   A short list grows with each message and pushes the message box
//   down the page; if the box was on the screen before, the page
//   follows so that it stays there;
// - a message changed in place (deleted): nothing moves.
// beforeUpdate notes the first and last message, and whether the list
// was at the bottom, just before LiveView changes the list; updated
// compares.
const ScrollToBottom = {
  mounted() {
    this.scrollToBottom()
    this.showChatEnd()
    window.requestAnimationFrame(() => this.showChatEnd())
  },
  beforeUpdate() {
    this.oldFirst = this.el.firstElementChild
    this.oldLast = this.el.lastElementChild
    // "Near": within 40 pixels, about one line of text.
    const distanceFromBottom = this.el.scrollHeight - this.el.scrollTop - this.el.clientHeight
    this.wasNearBottom = distanceFromBottom < 40
    this.chatEndWasOnScreen = this.chatEnd().getBoundingClientRect().bottom <= window.innerHeight
  },
  updated() {
    const first = this.el.firstElementChild
    const last = this.el.lastElementChild
    const addedAtTop = this.oldFirst && first !== this.oldFirst
    const addedAtBottom = last !== this.oldLast

    if (addedAtTop) {
      this.showEarlierAbove(this.oldFirst)
    } else if (addedAtBottom) {
      const isMine = last && last.hasAttribute("data-mine")
      if (this.wasNearBottom || isMine) {
        this.scrollToBottom()
        if (this.chatEndWasOnScreen) this.showChatEnd()
      }
    }
  },
  // Scrolls so that oldFirst's top is three quarters of the way down
  // the box: the newly added messages fill the box above it.
  showEarlierAbove(oldFirst) {
    const boxTop = this.el.getBoundingClientRect().top
    // Where oldFirst starts within the whole list, scrolled or not.
    const oldFirstTop = oldFirst.getBoundingClientRect().top - boxTop + this.el.scrollTop
    this.el.scrollTop = Math.max(0, oldFirstTop - this.el.clientHeight * 0.75)
  },
  scrollToBottom() { this.el.scrollTop = this.el.scrollHeight },
  chatEnd() { return document.querySelector("[data-chat-end]") || this.el },
  showChatEnd() {
    // How far the end is below the bottom of the screen, plus a little
    // room under it.
    let distance = this.chatEnd().getBoundingClientRect().bottom - window.innerHeight + 16
    // But no further than the top of what must stay on the screen,
    // with a little room above it. If the person has already scrolled
    // it away themselves, there is nothing to keep.
    const keep = document.querySelector("[data-chat-keep]")
    const keepTop = keep ? keep.getBoundingClientRect().top : -1
    if (keepTop >= 0) distance = Math.min(distance, keepTop - 8)
    if (distance > 0) window.scrollBy(0, distance)
  }
}

// The bio on the artist page (ArtistLive.Show). The server shortens it
// to a few lines (--bio-lines in app.css) and handles "Show full bio ›".
// This hook answers the one question the server can't: is the bio
// actually longer than those lines? If it is, the hook marks the bio
// with data-overflowing, and CSS then shows the button and fades out the
// last line. It checks again whenever the bio's box changes size (a tab
// switch, as the compact header allows fewer lines; a resized window),
// and once more when the site's fonts have finished loading: the real
// font can wrap the text onto more lines than the stand-in font did,
// while the shortened box keeps the same size, so the size watcher
// alone wouldn't notice.
// It sets the mark with this.js(), not directly, so LiveView keeps it
// when it next updates the page instead of removing it.
const BioClamp = {
  mounted() {
    this.text = this.el.querySelector("[data-bio-text]")
    this.observer = new ResizeObserver(() => this.check())
    this.observer.observe(this.text)
    this.check()
    document.fonts.ready.then(() => this.check())
  },
  destroyed() {
    this.observer.disconnect()
    this.gone = true
  },
  check() {
    // The fonts can finish loading after the visitor has left the page.
    if (this.gone) return

    const style = getComputedStyle(this.text)
    const lines = Number(style.getPropertyValue("--bio-lines"))
    const shortHeight = lines * parseFloat(style.lineHeight)
    // scrollHeight is the full text's height, even while it's cut off.
    const overflowing = this.text.scrollHeight > shortHeight + 1
    if (overflowing) {
      this.js().setAttribute(this.el, "data-overflowing", "")
    } else {
      this.js().removeAttribute(this.el, "data-overflowing")
    }
  }
}

// A row that scrolls sideways on phones, with "«" / "»" buttons:
// tapping scrolls the row by most of its width. "»" hides at the right
// end, "«" at the left end, so each shows only when there is more that
// way (as setUpScrollRow in docs/design/mockups/mockup.js). A row that
// fits shows neither. Used by the category bar under the header
// (Layouts.navlayout/1) and the home page's artist cards; each marks
// its parts with data-scroll-track, data-scroll-less, data-scroll-more.
// On wider screens CSS hides the buttons.
// It shows and hides the buttons with this.js(), not directly, so
// LiveView keeps them that way when it next updates the page.
const ScrollRow = {
  mounted() {
    const track = this.el.querySelector("[data-scroll-track]")
    const lessButton = this.el.querySelector("[data-scroll-less]")
    const moreButton = this.el.querySelector("[data-scroll-more]")

    const showOrHide = (button, hide) => {
      if (hide) {
        this.js().setAttribute(button, "hidden", "")
      } else {
        this.js().removeAttribute(button, "hidden")
      }
    }

    const updateButtons = () => {
      const atStart = track.scrollLeft <= 2
      const atEnd = track.scrollLeft + track.clientWidth >= track.scrollWidth - 2
      showOrHide(lessButton, atStart)
      showOrHide(moreButton, atEnd)
    }

    moreButton.addEventListener("click", () => {
      track.scrollBy({ left: track.clientWidth * 0.7, behavior: "smooth" })
    })
    lessButton.addEventListener("click", () => {
      track.scrollBy({ left: -track.clientWidth * 0.7, behavior: "smooth" })
    })
    track.addEventListener("scroll", updateButtons)
    // Re-check when the window (and so the row) changes size.
    this.resizeObserver = new ResizeObserver(updateButtons)
    this.resizeObserver.observe(track)
    updateButtons()
  },
  destroyed() {
    this.resizeObserver.disconnect()
  }
}

// Asking before a dangerous action, in our own box instead of the
// browser's plain "OK / Cancel" pop-up. Any clickable element with
// data-confirm gets it:
//
//   data-confirm         the question, shown as the heading (required)
//                        e.g. "Delete “Crow at Ross Bay”?"
//   data-confirm-detail  a sentence or two on what will happen (optional)
//   data-confirm-yes     words on the "yes" button (default "Yes, delete")
//   data-confirm-kind    "ordinary" for actions that are not dangerous,
//                        such as restoring: the "yes" button is then
//                        the main dark button instead of solid red
//
// How it works: phoenix_html (imported above) sends a
// "phoenix.link.click" event to the clicked element before anything else
// happens, and cancelling that event cancels the click. We listen first
// (the `true` below), stop the click, and open the box. If "yes" is
// chosen, we mark the element and click it again; the second time we let
// the click through. Stopping the event also keeps phoenix_html's own
// pop-up from appearing.
const confirmDialog = document.getElementById("confirm-dialog")

window.addEventListener("phoenix.link.click", event => {
  const element = event.target
  const question = element.getAttribute("data-confirm")
  if (!question || !confirmDialog) return

  event.stopPropagation()

  if (element.dataset.confirmed === "yes") {
    delete element.dataset.confirmed
    return
  }

  event.preventDefault()
  askToConfirm(element, question)
}, true)

function askToConfirm(element, question) {
  const detail = element.getAttribute("data-confirm-detail") || ""
  const yesWords = element.getAttribute("data-confirm-yes") || "Yes, delete"
  const ordinary = element.getAttribute("data-confirm-kind") === "ordinary"

  // textContent, not innerHTML: the words may contain a title typed by a
  // user, and must show as plain text.
  document.getElementById("confirm-title").textContent = question
  const detailEl = document.getElementById("confirm-detail")
  detailEl.textContent = detail
  detailEl.hidden = detail === ""

  const yesButton = document.getElementById("confirm-yes")
  yesButton.textContent = yesWords
  yesButton.classList.toggle("btn-danger-final", !ordinary)
  yesButton.classList.toggle("btn-main", ordinary)

  // The buttons sit in a <form method="dialog">, so pressing one closes
  // the box and leaves its value ("yes" / "no") in returnValue. Esc
  // closes it without a value.
  confirmDialog.returnValue = ""
  confirmDialog.addEventListener("close", () => {
    if (confirmDialog.returnValue === "yes") {
      element.dataset.confirmed = "yes"
      element.click()
    }
  }, {once: true})

  confirmDialog.showModal()
}

// Placeholders: features shown but not built yet (<.placeholder> in
// custom_components.ex). Pressing anything inside one shows a small note,
// "Not built yet: <what>", just below it, and does nothing else.
//
// How it works: we listen for clicks on the whole window, in the
// "capture" phase (the `true` below), which runs before LiveView and the
// browser itself handle the click. For a click inside a placeholder we
// cancel it (so a link goes nowhere, a button submits nothing) and show
// the note. The next click anywhere else, or Esc, hides it again.
const placeholderNote = document.getElementById("placeholder-note")

window.addEventListener("click", event => {
  if (!placeholderNote) return
  const placeholder = event.target.closest("[data-placeholder]")

  if (!placeholder) {
    placeholderNote.hidden = true
    return
  }

  event.preventDefault()
  event.stopPropagation()
  showPlaceholderNote(event.target, placeholder.getAttribute("data-placeholder"))
}, true)

window.addEventListener("keydown", event => {
  if (event.key === "Escape" && placeholderNote) placeholderNote.hidden = true
})

function showPlaceholderNote(pressed, what) {
  // The wrapper itself takes no space on the page, so we place the note
  // under the element that was actually pressed (its button or link, if
  // the click landed on, say, an icon inside one).
  const element = pressed.closest("button, a") || pressed
  const box = element.getBoundingClientRect()

  // textContent: shown as plain text, never as markup.
  placeholderNote.textContent = `Not built yet: ${what}`
  placeholderNote.hidden = false

  // Page coordinates (window position + how far the page is scrolled),
  // kept inside the window on the right.
  const noteWidth = placeholderNote.offsetWidth
  const rightmost = window.scrollX + document.documentElement.clientWidth - noteWidth - 16
  placeholderNote.style.left = `${Math.max(16, Math.min(window.scrollX + box.left, rightmost))}px`
  placeholderNote.style.top = `${window.scrollY + box.bottom + 6}px`
}

const csrfToken =document.querySelector("meta[name='csrf-token']").getAttribute("content")
const liveSocket = new LiveSocket("/live", Socket, {
  longPollFallbackMs: 2500,
  params: {_csrf_token: csrfToken},
  hooks: {...colocatedHooks, BioClamp, PhotoShrink, ScrollRow, ScrollToBottom},
})

// ---------- The phone header ----------
// The site hat (header + category bar) and the Menu of the phone header
// (Layouts.navlayout/1 and phone_menu; CSS "Phone header"). Scripts for
// the whole page rather than hooks, because hooks run only on LiveView
// pages and the header is also on pages without LiveView (the contact
// page). They look the elements up each time: a new page replaces them.
// Changes are made with liveSocket.js(), which works on any page and on
// LiveView pages keeps them when LiveView next updates the page (say, a
// new message arrives while the menu is open).
const pageJS = liveSocket.js()

const setOrRemove = (element, name, on) => {
  if (on) {
    pageJS.setAttribute(element, name, "")
  } else {
    pageJS.removeAttribute(element, name)
  }
}

// The Menu: its button opens and closes the panel; it also closes on a
// tap outside the menu, the Escape key, a tap on a link in it, and when
// a new page starts loading. Open means data-open on the menu (the CSS
// shows the panel) and aria-expanded="true" on the button (screen
// readers say whether it is open).
const phoneMenu = () => document.getElementById("phone-menu")
const phoneMenuIsOpen = () => {
  const menu = phoneMenu()
  return menu !== null && menu.hasAttribute("data-open")
}
const setPhoneMenuOpen = open => {
  const menu = phoneMenu()
  if (!menu) return
  setOrRemove(menu, "data-open", open)
  const button = menu.querySelector("[data-menu-button]")
  pageJS.setAttribute(button, "aria-expanded", open ? "true" : "false")
}

document.addEventListener("click", event => {
  const menu = phoneMenu()
  if (!menu) return
  if (event.target.closest("[data-menu-button]")) {
    setPhoneMenuOpen(!phoneMenuIsOpen())
  } else if (!menu.contains(event.target) || event.target.closest(".phone-menu-panel a")) {
    if (phoneMenuIsOpen()) setPhoneMenuOpen(false)
  }
})
document.addEventListener("keydown", event => {
  if (event.key === "Escape" && phoneMenuIsOpen()) {
    setPhoneMenuOpen(false)
    phoneMenu().querySelector("[data-menu-button]").focus()
  }
})
window.addEventListener("phx:page-loading-start", () => {
  if (phoneMenuIsOpen()) setPhoneMenuOpen(false)
})

// The site hat on phones: CSS keeps it at the top of the screen. Two
// attributes on it tell the CSS more:
//   data-scrolled     the page is scrolled at all (a thin shadow shows
//                     where the header ends)
//   data-cats-hidden  the category bar is slid away: set while scrolling
//                     down, removed on scrolling up a little or near the
//                     top. Never while the menu is open.
// On wider screens the CSS ignores both.
// stepPixels: how far the page must move one way before the bar hides
// or comes back, so a shaky finger doesn't make it flicker.
const stepPixels = 6
let lastScrollY = window.scrollY
let hatUpdateWaiting = false

const updateSiteHat = () => {
  hatUpdateWaiting = false
  const hat = document.getElementById("site-hat")
  if (!hat) return
  // Below 0 happens when an iPhone bounces at the top.
  const y = Math.max(window.scrollY, 0)
  setOrRemove(hat, "data-scrolled", y > 0)

  if (y <= hat.offsetHeight || phoneMenuIsOpen()) {
    setOrRemove(hat, "data-cats-hidden", false)
    lastScrollY = y
  } else if (y > lastScrollY + stepPixels) {
    setOrRemove(hat, "data-cats-hidden", true)
    lastScrollY = y
  } else if (y < lastScrollY - stepPixels) {
    setOrRemove(hat, "data-cats-hidden", false)
    lastScrollY = y
  }
}

// At most once per screen redraw, however often the browser reports scrolling.
window.addEventListener("scroll", () => {
  if (!hatUpdateWaiting) {
    hatUpdateWaiting = true
    requestAnimationFrame(updateSiteHat)
  }
}, {passive: true})
// A new page starts at the top with a fresh hat: set it up right away.
window.addEventListener("phx:page-loading-stop", updateSiteHat)
updateSiteHat()

// The server can ask for an element to be scrolled to the top of the
// screen (push_event "scroll-into-view" with the element's id), e.g. the
// artist's reviews after a page number is pressed: a LiveView patch
// otherwise keeps the scroll position.
window.addEventListener("phx:scroll-into-view", event => {
  const element = document.getElementById(event.detail.id)
  if (element) element.scrollIntoView({block: "start"})
})

// Opening a <dialog> as a full-screen overlay: a page sends "show-modal"
// to it with JS.dispatch("show-modal", to: "#the-dialog-id"), e.g. the
// product page's large view of a work. LiveView has no command of its own
// for this; the browser's showModal() dims the page behind the dialog,
// keeps keyboard focus inside it and closes it on Esc.
window.addEventListener("show-modal", event => {
  if (event.target instanceof HTMLDialogElement) event.target.showModal()
})

// A dialog with data-close-on-backdrop closes when the dark area around
// its content is clicked (that click lands on the dialog itself).
window.addEventListener("click", event => {
  const target = event.target
  if (target instanceof HTMLDialogElement && target.hasAttribute("data-close-on-backdrop")) {
    target.close()
  }
})

// In an open dialog with data-arrow-keys, the left and right arrow keys
// press its buttons marked data-arrow="prev" / data-arrow="next" (the
// product page's large view: step through the photos).
window.addEventListener("keydown", event => {
  if (event.key !== "ArrowLeft" && event.key !== "ArrowRight") return
  const dialog = document.querySelector("dialog[open][data-arrow-keys]")
  if (!dialog) return
  const which = event.key === "ArrowLeft" ? "prev" : "next"
  const button = dialog.querySelector(`[data-arrow="${which}"]`)
  if (button) {
    event.preventDefault()
    button.click()
  }
})

// Show progress bar on live navigation and form submits
topbar.config({barColors: {0: "#29d"}, shadowColor: "rgba(0, 0, 0, .3)"})
window.addEventListener("phx:page-loading-start", _info => topbar.show(300))
window.addEventListener("phx:page-loading-stop", _info => topbar.hide())

// connect if there are any LiveViews on the page
liveSocket.connect()

// expose liveSocket on window for web console debug logs and latency simulation:
// >> liveSocket.enableDebug()
// >> liveSocket.enableLatencySim(1000)  // enabled for duration of browser session
// >> liveSocket.disableLatencySim()
window.liveSocket = liveSocket

// The lines below enable quality of life phoenix_live_reload
// development features:
//
//     1. stream server logs to the browser console
//     2. click on elements to jump to their definitions in your code editor
//
if (process.env.NODE_ENV === "development") {
  window.addEventListener("phx:live_reload:attached", ({detail: reloader}) => {
    // Enable server log streaming to client.
    // Disable with reloader.disableServerLogs()
    reloader.enableServerLogs()

    // Open configured PLUG_EDITOR at file:line of the clicked element's HEEx component
    //
    //   * click with "c" key pressed to open at caller location
    //   * click with "d" key pressed to open at function component definition location
    let keyDown
    window.addEventListener("keydown", e => keyDown = e.key)
    window.addEventListener("keyup", _e => keyDown = null)
    window.addEventListener("click", e => {
      if(keyDown === "c"){
        e.preventDefault()
        e.stopImmediatePropagation()
        reloader.openEditorAtCaller(e.target)
      } else if(keyDown === "d"){
        e.preventDefault()
        e.stopImmediatePropagation()
        reloader.openEditorAtDef(e.target)
      }
    }, true)

    window.liveReloader = reloader
  })
}

