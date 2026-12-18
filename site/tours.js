// Each illustration shares the player's SVG clock. The three steps start at 0, 4 and 8 seconds.
const tourArt = `
  <defs>
    <filter id="lift" x="-40%" y="-50%" width="180%" height="220%">
      <feDropShadow dy="12" stdDeviation="13" flood-color="#22356f" flood-opacity=".18"/>
      <feDropShadow dy="2" stdDeviation="2" flood-color="#22356f" flood-opacity=".08"/>
    </filter>
    <g id="lights">
      <circle r="7" fill="#ff655e"/><circle cx="22" r="7" fill="#ffc247"/><circle cx="44" r="7" fill="#43c66b"/>
    </g>
    <linearGradient id="sunset" x2="0" y2="1">
      <stop stop-color="#6471ff"/><stop offset=".53" stop-color="#d2a3ff"/>
      <stop offset=".83" stop-color="#ffb29e"/><stop offset="1" stop-color="#ffe7a6"/>
    </linearGradient>
    <linearGradient id="surf" x2=".15" y2="1">
      <stop stop-color="#188eee"/><stop offset=".72" stop-color="#37d2ed"/><stop offset="1" stop-color="#adf9e6"/>
    </linearGradient>
    <symbol id="island" viewBox="0 0 400 300">
      <rect width="400" height="174" fill="url(#sunset)"/>
      <circle cx="263" cy="131" r="43" fill="#fff5bc"/>
      <path d="M0 62h81l25 5H0M400 82h-60l-22 5h82M92 104h65l23 4H74" fill="#fee8fa" opacity=".68"/>
      <path d="M0 165Q45 141 86 150T175 142Q192 137 231 165M286 165Q315 161 330 152T400 124V170Z" fill="#936ec7"/>
      <path d="M0 162h400v138H0Z" fill="url(#surf)"/>
      <path d="M209 164h100l-61 4 41 4-58 3 46 3-12 4-23-3 22-3-36-5 15-3Z" fill="#ffecae"/>
      <path d="M0 117Q39 103 67 130L105 152 143 168H0M400 142l-39 10-42 18h81Z" fill="#3552b3"/>
      <path d="M0 96q36 16 47 44l42 18 11 9 29 8H0Z" fill="#232e80"/>
      <path d="M0 197q80-9 146-4m70 6h45m-221 14h58m173 6h88m-219 17h37m32-6h19" fill="none" stroke="#b4f5ff" stroke-width="3" stroke-linecap="round"/>
      <path d="M161 208l51-5-8 10h-34Z" fill="#17377d"/>
      <path d="M190 143v58l-29 3ZM195 160l16 39-16 2Z" fill="#fff"/>
      <path d="M189 145l-12 3 12 4Z" fill="#ff5847"/>
      <path d="M400 224Q365 248 320 247T182 300H400Z" fill="#ffe1a4" stroke="#fff" stroke-width="5"/>
      <path d="M382 300q-38-40-18-111" fill="none" stroke="#223678" stroke-width="9"/>
      <path d="M363 191q-8-37-62-20 41-2 59 23-44-24-73 32 30-25 71-29-29 19-21 46l27-45 28 25q2-21-23-31l46-4q-19-23-46-2 27-31 3-48-9 17-9 53Z" fill="#202873"/>
      <path d="M127 63q12-3 19 10 1-12 14-15m9-8q10-1 13 6 4-8 10-9" stroke="#29367d" stroke-width="4" stroke-linecap="round" fill="none"/>
    </symbol>
  </defs>`;

function fade(start, end) {
  const enter = start ? `<animate attributeName="opacity" values="0;0;1" keyTimes="0;${start/(start+.3)};1" dur="${start+.3}s" fill="freeze"/>` : '';
  return enter + (end ? `<animate attributeName="opacity" from="1" to="0" begin="${end}s" dur=".3s" fill="freeze"/>` : '');
}

function cursor(points, clicks) {
  const duration = points.at(-1)[0];
  const times = points.map(([time]) => time / duration).join(';');
  const positions = points.map(([,x,y]) => x + ' ' + y).join(';');
  return `<g>
    <animateTransform attributeName="transform" type="translate" values="${positions}" keyTimes="${times}"
      dur="${duration}s" calcMode="spline" keySplines="${points.slice(1).map(() => '.36 0 .24 1').join(';')}" fill="freeze"/>
    ${clicks.map(time => `<circle fill="none" stroke="#3378ff" stroke-width="5" opacity="0">
      <animate attributeName="r" from="5" to="34" begin="${time}s" dur=".45s"/>
      <animate attributeName="opacity" values="0;.85;0" begin="${time}s" dur=".45s"/>
    </circle>`).join('')}
    <path d="M0 0 3 38 13 28 21 43 29 39 21 24 36 23Z" stroke-linejoin="round" stroke-width="3" stroke="white" fill="#142039"/>
  </g>`;
}

function captureScene() {
  function day(num, place, time, y) {
    return `<g transform="translate(0 ${y})">
      <rect width="484" height="104" rx="18" fill="#f4f5ff"/>
      <rect x="16" y="16" width="72" height="72" rx="15" fill="#e3e3ff"/>
      <text x="52" y="64" text-anchor="middle" fill="#5a53d9" font-weight="700" font-size="33">${num}</text>
      <text x="112" y="46" font-weight="650" font-size="26">${place}</text>
      <text x="112" y="79" font-size="21" fill="#67728f">${time}</text>
    </g>`;
  }
  return `
    <defs>
      <g id="itinerary">
        <use href="#island" width="184" height="138"/>
        <text x="210" y="41" font-size="32" font-weight="750">海岛三日游</text>
        <text x="210" y="81" fill="#67728f">周五出发 · 周日返程</text>
        <text x="210" y="122" fill="#6154d8" font-weight="650">行程清单</text>
        ${day('01','乘船上岛','10:30　码头集合',156)}
        ${day('02','日落航行','17:30　灯塔出发',276)}
        ${day('03','海边骑行','08:00　环岛公路',396)}
      </g>
      <marker id="knob" markerUnits="userSpaceOnUse" markerWidth="16" markerHeight="16" refX="8" refY="8">
        <circle cx="8" cy="8" r="6" fill="#4485ff" stroke="white" stroke-width="2"/>
      </marker>
      <clipPath id="paper"><rect x="104" y="96" width="512" height="288"/></clipPath>
      <g id="marked">
        <use href="#itinerary"/>
        <ellipse cx="144" cy="347" rx="52" ry="24" fill="none" stroke="#ff495d" stroke-width="5" transform="rotate(-6 144 347)"/>
      </g>
    </defs>
    <g>${fade(0,8.8)}
      <rect x="74" y="28" width="572" height="384" rx="22" fill="white" filter="url(#lift)"/>
      <use href="#lights" x="105" y="64"/>
      <text x="360" y="73" text-anchor="middle" font-weight="650" font-size="25">旅行计划</text>
      <g clip-path="url(#paper)">
        <g>
          <animateTransform attributeName="transform" type="translate" values="0 0;0 -240" begin="4.2s" dur="1.52s" calcMode="spline" keySplines=".33 .05 .25 1" fill="freeze"/>
          <use href="#itinerary" x="118" y="110"/>
        </g>
        <ellipse cx="262" cy="217" rx="52" ry="24" transform="rotate(-6 262 217)" stroke="#ff495d" stroke-width="5" fill="none" pathLength="100" stroke-dasharray="100" stroke-dashoffset="100">
          <animate attributeName="stroke-dashoffset" from="100" to="0" begin="6.5s" dur=".54s" fill="freeze"/>
        </ellipse>
      </g>
      <g>${fade(.47)}
        <path fill="none" stroke="#4186ff" stroke-width="4" marker-mid="url(#knob)" marker-start="url(#knob)" marker-end="url(#knob)">
          <animate attributeName="d" from="M104 96H105V97H104V96" to="M104 96H616V384H104V96"
            begin=".5s" dur="1.24s" calcMode="spline" keySplines=".36 0 .24 1" fill="freeze"/>
        </path>
      </g>
      <g>${fade(1.92,4.1)}
        <rect x="267" y="198" width="186" height="62" rx="17" fill="#172540"/>
        <text x="360" y="237" text-anchor="middle" fill="white" font-weight="600">↓　向下滚动</text>
      </g>
      <g>${fade(4.6)}
        <rect x="477" y="44" width="147" height="39" rx="12" fill="#e9f1ff"/>
        <text x="550" y="71" text-anchor="middle" fill="#265cce" font-size="20">2 段　+240</text>
        <rect x="471" y="309" width="110" height="52" rx="14" fill="#2459ed"/>
        <text x="526" y="344" text-anchor="middle" fill="white">标注</text>
      </g>
    </g>
    <g>${fade(8.1,9.2)}
      <rect x="285" y="186" width="150" height="66" rx="17" fill="#172540"/>
      <text x="360" y="229" fill="white" font-size="28" text-anchor="middle">空格</text>
    </g>
    <g>${fade(8.86)}
      <rect x="214" y="79" width="436" height="295" rx="21" fill="white" filter="url(#lift)"/>
      <text x="402" y="146" font-size="31" font-weight="700">预约船票</text>
      <text x="402" y="206">日落航行</text>
      <rect x="395" y="232" width="204" height="58" rx="12" fill="#ecf3ff"/>
      <text x="415" y="270" fill="#2459ed" font-weight="650">17:30　出发</text>
      <g>
        <animateTransform attributeName="transform" type="translate" from="120 0" to="0 0" begin="8.8s" dur=".75s" calcMode="spline" keySplines=".25 .75 .3 1" fill="freeze"/>
        <rect x="58" y="27" width="296" height="386" rx="20" fill="white" filter="url(#lift)"/>
        <text x="86" y="68" font-weight="650" font-size="23">贴图</text>
        <path d="M303 46l22 0-4 12 6 6h-26l6-6ZM314 64v10" stroke="#6350d8" fill="#6350d8" stroke-width="3"/>
        <use href="#marked" transform="translate(68 97) scale(.57)"/>
      </g>
    </g>
    ${cursor([[0,111,97],[.5,104,96],[1.74,616,384],[2.42,481,270],[4.1,481,270],[5.51,488,329],[5.8,531,334],[6.1,531,334],[6.5,316,216],[6.78,220,220],[7.06,316,216],[7.55,388,282],[8.8,388,282],[9.9,574,281],[12,574,281]], [.5,5.86])}`;
}

function clipboardScene() {
  const photo = (x, tint, label) => `<g transform="translate(${x} 236)">
    <rect width="177" height="147" rx="14" fill="#fff" stroke="#e0e5ed"/>
    <use href="#island" x="24" y="9" width="128" height="96"/>
    <rect x="24" y="9" width="128" height="96" fill="${tint}"/>
    <text x="88" y="134" text-anchor="middle" font-size="20">${label}</text>
  </g>`;
  return `
    <g>${fade(0,3.87)}
      <rect x="79" y="46" width="562" height="348" rx="24" fill="white" filter="url(#lift)"/>
      <use href="#lights" x="112" y="84"/>
      <text x="360" y="94" text-anchor="middle" font-size="26" font-weight="700">剪贴板</text>
      <path d="M80 121H640" stroke="#e6e9f1" stroke-width="2"/>
      <text x="118" y="177" font-weight="650">记录剪贴板</text>
      <rect x="535" y="147" width="66" height="38" rx="19" fill="#d7ddea">
        <animate attributeName="fill" to="#2077ed" begin=".78s" dur=".2s" fill="freeze"/>
      </rect>
      <circle cx="554" cy="166" r="16" fill="white"><animate attributeName="cx" to="582" begin=".78s" dur=".21s" fill="freeze"/></circle>
      <g>${fade(1.36)}
        <rect x="116" y="212" width="488" height="69" rx="14" fill="#f5f5fa"/>
        <use href="#island" x="130" y="222" width="66" height="49.5"/>
        <text x="216" y="254">帆船.jpg</text><text x="524" y="253" font-size="19" fill="#77839b">图片</text>
        <animateTransform attributeName="transform" type="translate" from="0 0" to="0 79" begin="2.42s" dur=".29s" fill="freeze"/>
      </g>
      <g>${fade(2.48)}
        <rect x="116" y="212" width="488" height="69" rx="14" fill="#fff1f8"/>
        <text x="152" y="255" fill="#c73481" font-weight="650">T</text>
        <text x="216" y="255">海滨路 18 号</text><text x="524" y="253" font-size="19" fill="#a53570">文字</text>
      </g>
    </g>
    <g>${fade(3.92)}
      <rect x="143" y="55" width="436" height="284" rx="21" fill="white" filter="url(#lift)"/>
      <use href="#lights" x="173" y="92"/>
      <text x="360" y="100" text-anchor="middle" font-weight="650">旅行笔记</text>

      <g>${fade(4,8.3)}
        <rect x="272" y="110" width="176" height="54" rx="16" fill="#1b2945"/>
        <text x="360" y="148" font-size="30" text-anchor="middle" fill="white">⌥⌘V</text>
      </g>
      <g>
        <animateTransform attributeName="transform" type="translate" from="0 290" to="0 0" calcMode="spline" keySplines=".25 .75 .2 1" begin="3.9s" dur=".58s" fill="freeze"/>
        <rect x="50" y="174" width="620" height="232" rx="24" fill="#f7f9fd" stroke="white" stroke-width="2" filter="url(#lift)"/>
        <g text-anchor="middle" font-weight="600" font-size="21">
          <rect x="74" y="185" width="86" height="39" rx="11" fill="#e0e8ff">
            <animate attributeName="x" to="265" begin="5.32s" dur=".21s" fill="freeze"/>
          </rect>
          <text y="212"><tspan x="117">全部</tspan><tspan x="213">文字</tspan><tspan x="308">图片</tspan><tspan x="404">文件</tspan><tspan x="500">收藏</tspan></text>
          <path d="M607 211l13 12" stroke="#7889a1" stroke-width="4"/><circle cx="600" cy="204" r="11" stroke="#7889a1" fill="none" stroke-width="4"/>
        </g>
        <g>${fade(0,5.31)}
          <rect x="76" y="236" width="177" height="147" rx="14" fill="#fff1f8"/>
          <text x="91" y="278" font-size="21">海滨路 18 号</text>
        </g>
        <g>
          <animateTransform attributeName="transform" type="translate" dur="5.72s" values="191 0;191 0;0 0" keyTimes="0;.94;1" fill="freeze"/>
          ${photo(76,'none','帆船.jpg')}${photo(267,'#3643c363','海湾.jpg')}
        </g>
        <g>${fade(5.62)}${photo(458,'#ff794e54','日落.jpg')}</g>
        <g>${fade(6.5)}
          <rect x="76" y="236" width="177" height="147" rx="14" fill="none" stroke="#e44290" stroke-width="4"/>
        </g>
      </g>
      <g>${fade(8.3,9.65)}
        <rect x="273" y="110" width="174" height="54" rx="16" fill="#1b2945"/>
        <text x="360" y="147" font-size="27" text-anchor="middle" fill="white">空格</text>
      </g>
      <g>${fade(8.42)}
        <animateTransform attributeName="transform" type="translate" from="35 191" to="0 0" begin="8.41s" dur=".67s" calcMode="spline" keySplines=".15 .55 .22 1" fill="freeze"/>
        <g>
          <animateTransform attributeName="transform" type="scale" from=".62" to="1" begin="8.41s" dur=".67s" fill="freeze"/>
          <rect x="55" y="16" width="206" height="212" rx="16" fill="white" filter="url(#lift)"/>
          <text x="75" y="54" font-weight="650" font-size="22">贴图</text>
          <path d="M218 37l14 14m-14 0 14-14" stroke="#75869b" stroke-width="3"/>
          <use href="#island" x="62" y="75" width="192" height="144"/>
        </g>
      </g>
      <g>${fade(9.72)}
        <rect x="275" y="109" width="292" height="51" rx="12" fill="#fff1f8"/>
        <text x="421" y="142" font-size="21" text-anchor="middle" fill="#a53570">剪贴板　海滨路 18 号</text>
      </g>
    </g>
    ${cursor([[0,399,259],[.78,576,167],[1.15,576,167],[2.07,469,213],[3.9,469,213],[5.32,320,211],[5.87,320,211],[6.5,188,296],[9,188,296],[10,231,327]], [.78])}`;
}

function recordScene() {
  const island = (x,y,w) => `<use href="#island" x="${x}" y="${y}" width="${w}" height="${w*.75}"/>`;
  const handle = (x,dx,start) => `
    <g>
      <animateTransform attributeName="transform" type="translate" from="0 0" to="${dx} 0" begin="${start}s" dur=".65s" fill="freeze"/>
      <rect x="${dx > 0 ? x-124 : x}" y="252" width="124" height="58" fill="#11224c" opacity=".72"/>
      <rect x="${x-11}" y="248" width="22" height="66" rx="6" fill="#2459ed"/>
      <path d="M${x} 268v26" stroke="white" stroke-width="4" stroke-linecap="round"/>
    </g>`;
  return `<g fill="#18243c" font-size="22" font-weight="600" text-anchor="middle">
    <g>${fade(0,3.88)}
      <rect x="64" y="39" width="592" height="362" rx="25" fill="white" filter="url(#lift)"/>
      <circle cx="110" cy="81" r="13" stroke="#e54053" stroke-width="3" fill="none"/><circle cx="110" cy="81" r="7" fill="#e54053"/>
      <text x="207" y="90" font-size="26">录屏与录音</text>
      <text x="584" y="90" fill="#2459ed">⌃⌥R</text>
      <rect x="94" y="110" width="532" height="48" rx="14" fill="#eff2f8"/>
      <rect x="365" y="114" width="142" height="40" rx="11" fill="white" stroke="#dbe3fc"/>
      <text y="142" font-size="21"><tspan x="146">屏幕</tspan><tspan x="281">自定义区域</tspan><tspan x="436" fill="#2459ed">应用窗口</tspan><tspan x="562">仅录音</tspan></text>
      <rect x="94" y="175" width="255" height="140" rx="14" fill="#ecf3ff"/>
      ${island(158,181,128)}
      <text x="221" y="302">海岛旅行</text>
      <g>${fade(1.17)}<rect x="94" y="175" width="255" height="140" rx="14" stroke="#2459ed" stroke-width="4" fill="none"/>
        <circle cx="322" cy="289" r="15" fill="#2459ed"/><path d="m315 289 5 5 9-11" fill="none" stroke="white" stroke-width="3"/>
      </g>
      <rect x="371" y="175" width="255" height="140" rx="14" fill="#f4f5f8"/>
      <rect x="434" y="185" width="128" height="91" rx="7" fill="white"/>
      <path d="M442 194h112" stroke="#ffce57" stroke-width="16" stroke-linecap="round"/>
      <path d="M451 221h62m-62 17h93m-93 17h75" stroke="#cbd3df" stroke-width="6" stroke-linecap="round"/>
      <text x="498" y="302">备忘录</text>
      <text x="195" y="365" fill="#576780" font-size="20">30 fps　·　仅录画面</text>
      <rect x="440" y="333" width="186" height="48" rx="14" fill="#df354c"/>
      <text x="533" y="365" fill="white">准备录制…</text>
    </g>
    <g>${fade(4,7.88)}
      <rect x="152" y="38" width="416" height="340" rx="18" fill="white" filter="url(#lift)"/>
      <use href="#lights" x="178" y="66"/><text x="360" y="74">海岛旅行</text>
      ${island(176,91,368)}
      <g>
        <animateTransform attributeName="transform" type="translate" from="0 28" to="0 0" begin="4s" dur=".38s" fill="freeze"/>
        <rect x="118" y="306" width="484" height="88" rx="23" fill="white" filter="url(#lift)"/>
        <circle cx="161" cy="350" r="10" fill="#ff4257"><animate attributeName="opacity" values="1;.48;1" dur="1s" repeatCount="4" begin="4s"/></circle>
        ${['00:00','00:01','00:02','00:03'].map((time,i)=>`<text x="232" y="360" font-size="31" opacity="0">${time}<set attributeName="opacity" to="1" begin="${4+i}s" dur="1s"/></text>`).join('')}
        <rect x="300" y="322" width="129" height="56" rx="14" fill="#edf2ff"/>
        <path d="M325 340v20m9-20v20" stroke="#2459ed" stroke-width="6"/><text x="383" y="358" fill="#2459ed">暂停</text>
        <rect x="443" y="322" width="139" height="56" rx="14" fill="#df354c"/>
        <rect x="465" y="341" width="18" height="18" rx="4" fill="white"/><text x="530" y="358" fill="white">停止</text>
      </g>
    </g>
    <g>${fade(8)}
      <rect x="64" y="34" width="592" height="372" rx="24" fill="white" filter="url(#lift)"/>
      <text x="150" y="76" font-size="25">裁剪视频</text><text x="550" y="75" fill="#576780" font-size="19">海岛旅行.mov</text>
      <rect x="96" y="94" width="528" height="134" rx="12" fill="#162137"/>
      ${island(271,94,178)}
      <clipPath id="film"><rect x="96" y="252" width="528" height="58" rx="9"/></clipPath>
      <g clip-path="url(#film)">
        ${Array.from({length:6},(_,i)=>island(96+i*88,248,88)).join('')}
        <rect x="96" y="252" width="528" height="58" fill="none" stroke="#2459ed" stroke-width="10"/>
        ${handle(107,102,8.54)}${handle(613,-94,9.83)}
        <path d="M360 252v58" stroke="white" stroke-width="3"/>
      </g>
      <circle cx="120" cy="357" r="23" fill="#2459ed"/><path d="M114 346v22l17-11Z" fill="white"/>
      <text x="235" y="365" fill="#576780" font-size="19">空格预览</text>
      <rect x="442" y="332" width="182" height="50" rx="14" fill="#2459ed"/>
      <text x="533" y="365" fill="white">导出副本…</text>
    </g>
    ${cursor([[0,462,140],[.38,462,140],[1.05,260,237],[1.61,260,237],[2.6,573,366],[4,573,366],[4.8,323,190],[5.35,323,190],[6.45,553,361],[7.9,553,361],[8.54,107,281],[9.19,209,281],[9.83,613,281],[10.48,519,281],[11.05,574,369],[12,574,369]], [1.17,3.77,7.78,8.54,9.83,11.62])}
  </g>`;
}

function windowsScene() {
  const tile = (key,x,y,w,h,highlight = false) => `
    <rect x="${x}" y="${y}" width="${w}" height="${h}" rx="7" fill="${highlight ? '#64cbff' : '#525f76'}"/>
    <text x="${x+w/2}" y="${y+h/2+7}" fill="${highlight ? '#102749' : '#fff'}">${key}</text>`;
  return `<g text-anchor="middle" font-size="22" font-weight="600">
    <linearGradient id="sea" x2=".8" y2="1">
      <stop stop-color="#66d5ff"/><stop offset=".55" stop-color="#4269ed"/><stop offset="1" stop-color="#913ae8"/>
    </linearGradient>
    <rect x="40" y="36" width="640" height="368" rx="24" fill="url(#sea)" filter="url(#lift)"/>
    <clipPath id="desktop"><rect x="40" y="36" width="640" height="368" rx="24"/></clipPath>
    <g clip-path="url(#desktop)" fill="none">
      <path d="M-14 375C273 293 141 38 365-42" stroke="#8befee" stroke-width="68" opacity=".38"/>
      <path d="M3 445C293 379 134 80 514-17" stroke="#fff" stroke-width="5" opacity=".36"/>
      <path d="M136 491C464 329 294 165 729 59" stroke="#ffc5ff" stroke-width="95" opacity=".25"/>
    </g>
    <g fill="#18243c">
      <animateTransform attributeName="transform" type="translate" values="0 0;171 0;159 0" keyTimes="0;.8;1" begin="8.33s" dur=".76s" calcMode="spline" keySplines=".3 0 .15 1;.25 .1 .22 1" fill="freeze"/>
      <rect x="213" y="49" width="294" height="342" rx="15" fill="white" filter="url(#lift)"/>
      <use href="#lights" x="235" y="78"/><text x="376" y="86">海岛旅行</text>
      <use href="#island" x="228" y="105" width="264" height="198"/>
      <path d="M239 332h146M239 356h207" stroke="#dbe5f4" stroke-width="10" stroke-linecap="round"/>
    </g>
    <g>${fade(.58,2)}
      <rect x="278" y="307" width="164" height="68" rx="16" fill="#172339" filter="url(#lift)"/>
      <text x="360" y="353" fill="white" font-size="35">⌃⌥W</text>
    </g>
    <g fill="white">${fade(2.02,8.12)}
      <rect x="40" y="36" width="640" height="368" rx="24" fill="#172337"/>
      <text x="112" y="106" font-size="24">海岛旅行</text>
      <rect x="62" y="126" width="318" height="202" rx="13" fill="url(#sea)"/>
      <g>
        <animateTransform attributeName="transform" type="translate" values="0 0;-78 0;-78 0;78 0" keyTimes="0;.21;.79;1" begin="4.33s" dur="1.65s" calcMode="spline" keySplines=".3 .2 .2 1;0 0 1 1;.3 .2 .2 1" fill="freeze"/>
        <rect x="145" y="131" width="152" height="192" rx="10" stroke="#63d1ff" stroke-width="3" filter="url(#lift)"/>
        <use href="#lights" transform="translate(158 146) scale(.56)"/>
        <use href="#island" x="153" y="160" width="136" height="102"/>
        <path d="M162 281h81m-81 18h111" stroke="#dbe5f4" stroke-width="6" stroke-linecap="round"/>
      </g>
      <rect x="400" y="54" width="260" height="332" rx="18" fill="#2a364b" stroke="#475369"/>
      <text x="471" y="91" font-size="24">窗口分屏</text>
      <path d="m623 74 13 13m0-13-13 13" stroke="white" stroke-width="3" stroke-linecap="round"/>
      <g font-size="19" fill="#d9e3f5">
        <text x="464" y="128">左右分屏</text><text x="586" y="128">四角分屏</text>
        <text x="453" y="255">三等分</text><text x="575" y="255">单窗口</text>
      </g>
      ${tile(1,417,139,52,81)}${tile(2,474,139,52,81)}
      ${[3,4,5,6].map((n,i)=>tile(n,536+(i%2)*57,139+Math.floor(i/2)*43,52,38)).join('')}
      ${[7,8,9].map((n,i)=>tile(n,417+i*38,267,33,92)).join('')}
      ${tile('0',536,267,109,43)}${tile('⇧0',536,316,109,43)}
      <g>${fade(4.33,5.63)}${tile(1,417,139,52,81,true)}<text x="344" y="106" fill="#64cbff">左半屏</text></g>
      <g>${fade(5.67)}${tile(2,474,139,52,81,true)}<text x="344" y="106" fill="#64cbff">右半屏</text></g>
    </g>
    ${cursor([[0,450,280],[.65,440,248],[2.25,440,248],[2.75,369,322],[3.7,369,322],[4.37,453,192],[5.25,453,192],[5.98,508,192],[8.39,508,192],[9.4,282,343],[12,282,343]], [.34,8.09])}
  </g>`;
}

function filesScene() {
  return `
    <g fill="#18243c" stroke="none" font-size="23" font-weight="550">
      <rect x="62" y="54" width="596" height="332" rx="24" fill="white" filter="url(#lift)"/>
      <use href="#lights" x="96" y="91"/>
      <path stroke="#E6EAF0" stroke-width="2" d="M62 126H658"/>
      <g>${fade(0, 4)}
        <text x="360" y="100" text-anchor="middle" font-size="26" font-weight="700">Finder 右键菜单</text>
        <text x="100" y="177" fill="#66758D" font-size="20">常用操作</text>
        <g fill="white" stroke="#AFBACA" stroke-width="2">
          <rect x="100" y="204" width="26" height="26" rx="7"/><rect x="100" y="259" width="26" height="26" rx="7"/><rect x="100" y="314" width="26" height="26" rx="7"/>
        </g>
        <text x="142" y="225">新建文本文件 · TXT</text><text x="142" y="280">拷贝路径</text><text x="142" y="335">进入终端</text>
        <rect x="359" y="148" width="273" height="209" rx="15" fill="#F3F6FA"/>
        <text x="384" y="189" font-weight="650">一级菜单预览</text>
        <g>
          <animateTransform attributeName="transform" type="translate" values="0 0;0 60" begin="1.25s" dur=".24s" fill="freeze"/>
          <text x="384" y="247">iTools 访达工具</text><path d="M591 231l8 8-8 8" fill="none" stroke="#647189" stroke-width="3"/>
        </g>
        <g>${fade(1.2)}
          <rect x="99" y="258" width="28" height="28" rx="7" fill="#2077ED"/>
          <path d="M105 272l6 6 10-13" fill="none" stroke="white" stroke-width="3.5" stroke-linecap="round"/>
        </g>
        <g>${fade(1.45)}
          <rect x="372" y="213" width="247" height="51" rx="10" fill="#DDEAFF"/>
          <text x="384" y="247" fill="#1759C5" font-weight="650">iTools · 拷贝路径</text>
        </g>
      </g>
      <g>${fade(4, 8.35)}
        <text x="360" y="100" text-anchor="middle" font-size="26" font-weight="700">海岛旅行</text>
        <g fill="#BEC9DC"><rect x="559" y="82" width="19" height="19" rx="4"/><path d="M590 83H617M590 92H617M590 101H617" stroke="#BEC9DC" stroke-width="4"/></g>
        <clipPath id="thumb"><rect x="124" y="167" width="148" height="126" rx="12"/></clipPath>
        <g clip-path="url(#thumb)"><use href="#island" x="114" y="167" width="168" height="126"/></g>
        <g fill="#68BCFA"><path d="M345 193Q345 180 358 180H382L398 194H451Q464 194 464 207V274H345Z"/><rect x="345" y="205" width="119" height="73" rx="10" fill="#93D9FF"/></g>
        <text x="405" y="333" text-anchor="middle">行程</text>
        <g>${fade(5)}
          <rect x="117" y="160" width="162" height="140" rx="17" stroke="#2883F5" stroke-width="4" fill="none"/>
          <rect x="132" y="307" width="132" height="36" rx="7" fill="#2475EB"/>
        </g>
        <text x="198" y="333" text-anchor="middle">帆船.jpg<set attributeName="fill" to="white" begin="5s" fill="freeze"/></text>
        <g>${fade(5.05, 8.2)}
          <rect x="283" y="147" width="319" height="215" rx="18" fill="#F5F7FB" stroke="white" stroke-width="2" filter="url(#lift)"/>
          <text x="307" y="190">打开</text><path d="M297 211H588M297 283H588" stroke="#D1DAE5" stroke-width="2"/>
          <rect x="293" y="220" width="299" height="54" rx="10" fill="#2176ED" opacity="0"><set attributeName="opacity" to="1" begin="6.15s" fill="freeze"/></rect>
          <text x="307" y="255">iTools · 拷贝路径<set attributeName="fill" to="white" begin="6.15s" fill="freeze"/></text>
          <text x="307" y="329">iTools 访达工具</text><path d="M559 313l8 8-8 8" fill="none" stroke="#647189" stroke-width="3"/>
        </g>
      </g>
      <g>${fade(8.35)}
        <text x="360" y="100" text-anchor="middle" font-size="26" font-weight="700">备忘录</text>
        <text x="102" y="183" font-size="30" font-weight="700">海岛旅行 · 封面素材</text>
        <path stroke="#F0A125" stroke-width="3" d="M105 210V243"><set attributeName="opacity" to="0" begin="9.85s" fill="freeze"/></path>
        <g>${fade(9.3)}
          <rect x="304" y="282" width="112" height="65" rx="15" fill="#18243C"/>
          <text x="360" y="327" font-size="33" font-weight="650" text-anchor="middle" fill="white">⌘ V</text>
        </g>
        <g>${fade(9.85)}
          <rect x="98" y="203" width="495" height="48" rx="10" fill="#FFF3CF"/>
          <text x="110" y="235" font-size="24">/Users/Lin/Pictures/海岛旅行/帆船.jpg</text>
        </g>
      </g>
      ${cursor([[0,295,300],[.45,267,288],[1.2,112,273],[1.7,112,273],[2.55,543,251],[3.9,543,251],[5,250,215],[5.55,250,215],[6.2,348,249],[6.6,537,248],[8.18,537,248],[9.2,524,332]], [1.2,5,8.18])}
    </g>`;
}

function monitorScene() {
  function metric(x, label, subtitle, time) {
    return `<g transform="translate(${x} 230)">
      <text font-weight="650" font-size="27">${label}</text>
      <text y="40" font-weight="450" font-size="19" fill="#68758B">${subtitle}</text>
      <rect x="140" y="-29" width="62" height="36" rx="18" fill="#DCE3EE">
        <animate attributeName="fill" to="#2077ED" begin="${time}s" dur=".18s" fill="freeze"/>
      </rect>
      <circle cx="158" cy="-11" r="15" fill="white"><animate attributeName="cx" to="184" begin="${time}s" dur=".18s" fill="freeze"/></circle>
    </g>`;
  }
  function chart(x, name, value, line, color, fill, delay) {
    return `<g transform="translate(${x} 252)">
      <rect width="250" height="128" rx="16" fill="${fill}"/>
      <text x="18" y="41" font-size="23" font-weight="600">${name}</text>
      <text x="232" y="43" text-anchor="end" font-size="33" font-weight="700" fill="${color}">${value}</text>
      <path d="M18 84H232" stroke="${color}" stroke-opacity=".18" stroke-dasharray="4 4" stroke-width="2"/>
      <path d="${line}" stroke="${color}" fill="none" pathLength="100" stroke-dasharray="100" stroke-dashoffset="100" stroke-width="4" stroke-linecap="round" stroke-linejoin="round">
        <animate attributeName="stroke-dashoffset" from="100" to="0" begin="${delay}s" dur="1.45s" fill="freeze"/>
      </path>
    </g>`;
  }
  return `
    <g fill="#18243c" stroke="none" font-size="23" font-weight="550">
      <rect x="48" y="30" width="624" height="70" rx="19" fill="#18243C"/>
      <g fill="white">
        <text x="78" y="73" font-size="24" font-weight="650">访达</text>
        <path d="M484 60Q499 47 514 60M490 66Q499 58 508 66M497 72Q499 70 501 72" stroke="white" stroke-width="4" fill="none" stroke-linecap="round"/>
        <rect x="532" y="55" width="35" height="20" rx="5" stroke="white" fill="none" stroke-width="2"/>
        <rect x="536" y="59" width="25" height="12" rx="2"/><rect x="570" y="61" width="3" height="8" rx="1"/>
        <text x="588" y="73" font-size="22">10:24</text>
        <g>${fade(0, .8)}<circle cx="435" cy="53" r="5"/><rect x="430" y="62" width="10" height="20" rx="5"/></g>
        <g text-anchor="middle">
          <g>${fade(.8)}
            <animateTransform attributeName="transform" type="translate" values="0 0;-84 0" begin="2.05s" dur=".22s" fill="freeze"/>
            <text x="435" y="60" font-size="24" font-weight="700">28%</text><text x="435" y="85" font-size="18">CPU</text>
          </g>
          <g>${fade(2.23)}<text x="435" y="60" font-size="24" font-weight="700">64%</text><text x="435" y="85" font-size="18">MEM</text></g>
        </g>
      </g>
      <g>${fade(0, 4.82)}
        <rect x="86" y="137" width="548" height="250" rx="22" fill="white" filter="url(#lift)"/>
        <use href="#lights" x="120" y="172"/>
        <text x="360" y="181" text-anchor="middle" font-weight="700" font-size="26">菜单栏显示</text>
        ${metric(120, 'CPU', '所有核心的平均使用率', .8)}
        ${metric(390, '内存', '已用内存百分比', 2.05)}
        <rect x="109" y="295" width="502" height="68" rx="13" fill="#F1F5FA"/>
        <text x="130" y="337" font-size="21" fill="#67748B">显示预览</text>
        <g>${fade(.8)}<text x="270" y="337" fill="#235ED1">CPU 28%</text></g>
        <g>${fade(2.05)}<text x="427" y="337" fill="#067E99">内存 64%</text></g>
      </g>
      <g>${fade(4.82)}
        <g fill="white" filter="url(#lift)">
          <rect x="80" y="119" width="560" height="146" rx="22">
            <animate attributeName="height" to="282" begin="8s" dur=".32s" fill="freeze"/>
          </rect>
          <path d="M331 121L351 103L371 121Z"/>
        </g>
        <text x="110" y="165" font-weight="700" font-size="29">iTools</text><text x="210" y="164" font-size="21" fill="#61718A">快捷操作</text>
        <path d="M590 143l18 18M608 143l-18 18" stroke="#8391A5" stroke-width="3" stroke-linecap="round"/>
        <rect x="102" y="184" width="516" height="58" rx="13" fill="#F1F5FA"/>
        <path d="M120 214h8l6-16 9 31 6-15h9" stroke="#009DBC" stroke-width="3.5" stroke-linejoin="round" fill="none"/>
        <text x="172" y="221" font-size="21">CPU 28%　内存 64%　GPU 12%</text>
        <g fill="#1A60D8" font-weight="650" text-anchor="end" font-size="21">
          <g>${fade(4.82, 8)}<text x="600" y="221">查看曲线</text></g>
          <g>${fade(8)}<text x="600" y="221">收起</text></g>
        </g>
        <g>${fade(8.2)}
          ${chart(102, 'CPU', '28%', 'M18 97L33 91 49 99 62 81 78 90 93 83 109 59 125 73 141 67 157 81 173 85 189 97 206 93 221 84 232 90', '#2466E5', '#EAF2FF', 8.48)}
          ${chart(368, '内存', '64%', 'M18 94L33 94 47 87 61 88 76 82 95 84 111 74 126 77 149 73 167 73 181 68 200 71 217 65 232 66', '#00849E', '#E0F8FA', 8.8)}
        </g>
      </g>
      ${cursor([[0,184,310],[.8,287,218],[1.2,287,218],[2.05,552,219],[2.5,552,219],[3,588,258],[3.95,588,258],[4.82,351,53],[5.28,351,53],[6.1,635,241],[7.25,635,241],[7.87,587,222],[8.5,587,222],[9.4,635,289]], [.8,2.05,4.82])}
    </g>`;
}

const tourScenes = {
  capture: captureScene, record: recordScene, clipboard: clipboardScene,
  files: filesScene, windows: windowsScene, monitor: monitorScene
};

// Keep only the selected scene in the DOM, including its SVG definitions.
function setupTours() {
  const player = document.querySelector('#player').content.firstElementChild.cloneNode(true);
  const svg = player.querySelector('.scene');
  if (!svg.pauseAnimations || !window.IntersectionObserver) return;
  const play = player.querySelector('button');
  const progress = player.querySelector('input');
  const time = player.querySelector('.time');
  const name = player.querySelector('.step-name');
  const motion = matchMedia('(prefers-reduced-motion: reduce)');
  const dialog = document.querySelector('dialog');
  const duration = Number(progress.max);
  const format = seconds => '0:' + String(Math.floor(seconds)).padStart(2, '0');
  let active, buttons, frame, current, requested, visible = false;
  document.querySelector('.tour-intro span').hidden = false;

  function render(seconds) {
    progress.value = seconds;
    progress.style.setProperty('--progress', seconds / duration * 100 + '%');
    const stamp = format(seconds) + ' / ' + format(duration);
    if (time.textContent !== stamp) time.textContent = stamp;
    const index = Math.min(buttons.length - 1, Math.floor(seconds / 4));
    if (current === index) return;
    current = index;
    name.textContent = buttons[index].querySelector('b').textContent;
    buttons.forEach((button, i) => button.setAttribute('aria-current', i === index ? 'step' : 'false'));
  }

  function tick() {
    const seconds = svg.getCurrentTime();
    if (seconds >= duration) {
      seek(duration, false);
      return;
    }
    if (Math.abs(progress.valueAsNumber - seconds) >= .05) render(seconds);
    frame = requestAnimationFrame(tick);
  }

  function sync() {
    cancelAnimationFrame(frame);
    const playing = requested && visible && !document.hidden && !dialog.open;
    if (playing) {
      svg.unpauseAnimations();
      frame = requestAnimationFrame(tick);
    } else {
      svg.pauseAnimations();
    }
    const ended = svg.getCurrentTime() >= duration;
    const label = playing ? '暂停演示' : ended ? '重新播放' : '播放演示';
    play.setAttribute('aria-label', label);
    play.title = label;
    play.querySelector('use').setAttribute('href', playing ? '#pause' : ended ? '#replay' : '#play');
  }

  function seek(seconds, run) {
    requested = run;
    svg.setCurrentTime(seconds);
    render(seconds);
    sync();
  }

  play.addEventListener('click', () => {
    if (!visible) player.scrollIntoView({block: 'center'});
    const at = svg.getCurrentTime();
    seek(at >= duration ? 0 : at, svg.animationsPaused());
  });
  progress.addEventListener('input', () => seek(Number(progress.value), false));
  new IntersectionObserver(entries => {
    visible = entries.at(-1).intersectionRatio >= .5;
    sync();
  }, {threshold: .5}).observe(player);
  document.addEventListener('visibilitychange', sync);
  new MutationObserver(sync).observe(dialog, {attributes: true, attributeFilter: ['open']});
  motion.addEventListener('change', () => {
    if (motion.matches) seek(current * 4 + 3, false);
  });

  for (const item of document.querySelectorAll('.lesson li')) {
    const button = document.createElement('button');
    button.append(...item.childNodes);
    item.append(button);
    button.addEventListener('click', () => {
      const start = buttons.indexOf(button) * 4;
      if (player.getBoundingClientRect().top < document.querySelector('header').offsetHeight) {
        player.scrollIntoView({block: 'start'});
      }
      const run = requested || (!motion.matches && svg.getCurrentTime() >= duration);
      seek(run ? start : start + 3, run);
    });
  }

  return (id, panel) => {
    if (id === active) return;
    active = id;
    buttons = [...panel.querySelectorAll('li button')];
    current = -1;
    panel.prepend(player);
    svg.innerHTML = tourArt + tourScenes[id]();
    seek(motion.matches ? 3 : 0, !motion.matches);
  };
}
