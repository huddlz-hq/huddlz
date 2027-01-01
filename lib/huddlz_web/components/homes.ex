defmodule HuddlzWeb.Components.Homes do
  @moduledoc """
  A few homes under the sun, or under the moon when the page is dark. Only
  decoration, so it is hidden from screen readers.
  """
  use Phoenix.Component

  def homes(assigns) do
    ~H"""
    <svg class="homes" aria-hidden="true" viewBox="0 0 400 168">
      <defs>
        <g id="homes-tree">
          <path fill="#5fdca0" d="M-5 0Q-24-3-18-30Q-12-65-2-69C10-76 23-24 17-10Q13 2-5 0Z" />
          <path d="M0 12V-42M0-15l-9-10M0-30l6-7" />
        </g>
        <g id="homes-window" fill="#fff0b0">
          <rect x="-5" y="-8" width="10" height="16" rx="1" /><path d="M-5-1H5" />
        </g>
        <g id="homes-bird" fill="none"><path d="M0 0q7 0 10 6q2-6 9-7" /></g>
      </defs>
      <g
        fill="none"
        stroke="var(--text)"
        stroke-width="2.4"
        stroke-linecap="round"
        stroke-linejoin="round"
      >
        <use href="#homes-bird" transform="translate(115 35) rotate(-8) scale(.8)" /><use
          href="#homes-bird"
          transform="translate(140 18) scale(.57)"
        />
        <g stroke="#1b1503">
          <circle class="by-day" cx="297" cy="64" r="43" fill="#ffd21f" />
          <g class="by-night" fill="#ffd21f">
            <path d="M319 12a43 43 0 1 0 39 60A48 48 0 0 1 319 12Z" />
            <path
              stroke="none"
              d="M351 13l3 10 9 3-9 3-3 10-3-10-10-3 10-3zM75 12l2 8 8 2-8 2-2 8-2-8-8-2 8-2zM252 25l2 6 6 2-6 2-2 6-2-6-6-2 6-2z"
            />
          </g>
          <path
            fill="#fff"
            d="M220 64h62q-2-11-15-10c-2-17-31-18-34-1q-11-1-13 11ZM13 59h58q-2-10-14-10c-3-21-30-17-32 0q-11 1-12 10Z"
          />
          <path fill="#c9b1ff" d="M2 133Q90 40 242 107Q358 53 406 71V172H-6Z" />
          <path fill="#5fdca0" d="M6 126Q57 104 111 121Q240 83 404 109V176H-5Z" />
          <use href="#homes-tree" transform="translate(37 122) scale(.92)" />
          <use href="#homes-tree" transform="translate(366 111) scale(1.1)" />
          <path fill="#fff" d="M53 142V99L84 69L116 99V142Z" />
          <path fill="#c9b1ff" d="M116 99h44v43h-44Z" />
          <path fill="#5a2db5" d="M46 102l38-39h42l40 39h-50L84 71l-31 31Z" />
          <use href="#homes-window" x="68" y="115" /><use href="#homes-window" x="102" y="115" /><use
            href="#homes-window"
            x="131"
            y="115"
          />
          <path fill="#ffd21f" d="M78 142v-26a7 7 0 0114 0v26" />
          <path fill="#ffd21f" d="M255 139V92l34-29 30 29v47Z" />
          <path fill="#ffb27d" d="M319 93h24v46h-24Z" />
          <path fill="#fff" d="M248 95l41-39h27l36 39h-33l-30-31-33 31Z" />
          <use href="#homes-window" x="273" y="112" /><use href="#homes-window" x="304" y="112" /><use
            href="#homes-window"
            x="332"
            y="112"
          />
          <path fill="#5a2db5" d="M282 139v-25a6 6 0 0112 0v25Z" />
          <use href="#homes-tree" transform="translate(254 128) scale(.8)" />
          <path fill="#5a2db5" d="M138 146V77l45-43 41 43v69Z" />
          <path fill="#c9b1ff" d="M224 77h20v69h-20Z" />
          <path fill="#ffd21f" d="M213 49V29h12v36" />
          <path fill="#fff" d="M130 81l52-55h23l48 55h-29l-42-46-44 46Z" />
          <path d="M182 26l50 55" />
          <circle cx="182" cy="63" r="8" fill="#ffd21f" />
          <use href="#homes-window" x="156" y="93" /><use href="#homes-window" x="182" y="93" /><use
            href="#homes-window"
            x="208"
            y="93"
          />
          <use href="#homes-window" x="156" y="123" /><use href="#homes-window" x="208" y="123" />
          <path fill="#ffd21f" d="M172 146v-24a10 10 0 0120 0v24Z" /><path d="M187 132h-1" />
          <path
            fill="#5fdca0"
            d="M-69 176Q-45 144-8 144q3-26 26-23q16-16 30 4q18-3 22 17q65-3 106 3q77-11 138-9q4-25 30-15q8-20 29-8q14-20 32-5v66Z"
          />
          <path fill="#fff0b0" d="M176 145Q105 154 126 173H225Q154 157 192 143" />
          <path d="M9 151l-4-4m4 4 3-6m65 12-3-4m3 4 4-5m182 0-3-4m3 4 5-6m74 10-4-6m4 6 4-5m29-17-4-4m4 4 3-6" />
        </g>
      </g>
    </svg>
    """
  end
end
