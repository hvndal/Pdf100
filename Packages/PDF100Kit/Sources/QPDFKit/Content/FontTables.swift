import Foundation

/// Glyph names, encodings and the metrics of the 14 standard fonts, packed as text so the compiler stays fast.
enum FontTables {
    /// Glyph name, colon, hex code points. From the Adobe Glyph List (BSD-3-Clause).
    static let glyphList = """
        A:41 AE:C6 AEacute:1FC AEmacron:1E2 Aacute:C1 Abreve:102 Abreveacute:1EAE Abrevecyrillic:4D0 Abrevedotbelow:1EB6 Abrevegrave:1EB0 Abrevehookabove:1EB2 Abrevetilde:1EB4 Acaron:1CD Acircle:24B6
        Acircumflex:C2 Acircumflexacute:1EA4 Acircumflexdotbelow:1EAC Acircumflexgrave:1EA6 Acircumflexhookabove:1EA8 Acircumflextilde:1EAA Acyrillic:410 Adblgrave:200 Adieresis:C4
        Adieresiscyrillic:4D2 Adieresismacron:1DE Adotbelow:1EA0 Adotmacron:1E0 Agrave:C0 Ahookabove:1EA2 Aiecyrillic:4D4 Ainvertedbreve:202 Alpha:391 Alphatonos:386 Amacron:100 Aogonek:104 Aring:C5
        Aringacute:1FA Aringbelow:1E00 Atilde:C3 Aybarmenian:531 B:42 Bcircle:24B7 Bdotaccent:1E02 Bdotbelow:1E04 Becyrillic:411 Benarmenian:532 Beta:392 Bhook:181 Blinebelow:1E06 Btopbar:182 C:43
        Caarmenian:53E Cacute:106 Ccaron:10C Ccedilla:C7 Ccedillaacute:1E08 Ccircle:24B8 Ccircumflex:108 Cdot:10A Cdotaccent:10A Chaarmenian:549 Cheabkhasiancyrillic:4BC Checyrillic:427
        Chedescenderabkhasiancyrillic:4BE Chedescendercyrillic:4B6 Chedieresiscyrillic:4F4 Cheharmenian:543 Chekhakassiancyrillic:4CB Cheverticalstrokecyrillic:4B8 Chi:3A7 Chook:187 Coarmenian:551
        D:44 DZ:1F1 DZcaron:1C4 Daarmenian:534 Dafrican:189 Dcaron:10E Dcedilla:1E10 Dcircle:24B9 Dcircumflexbelow:1E12 Dcroat:110 Ddotaccent:1E0A Ddotbelow:1E0C Decyrillic:414 Deicoptic:3EE
        Delta:2206 Deltagreek:394 Dhook:18A Digammagreek:3DC Djecyrillic:402 Dlinebelow:1E0E Dslash:110 Dtopbar:18B Dz:1F2 Dzcaron:1C5 Dzeabkhasiancyrillic:4E0 Dzecyrillic:405 Dzhecyrillic:40F E:45
        Eacute:C9 Ebreve:114 Ecaron:11A Ecedillabreve:1E1C Echarmenian:535 Ecircle:24BA Ecircumflex:CA Ecircumflexacute:1EBE Ecircumflexbelow:1E18 Ecircumflexdotbelow:1EC6 Ecircumflexgrave:1EC0
        Ecircumflexhookabove:1EC2 Ecircumflextilde:1EC4 Ecyrillic:404 Edblgrave:204 Edieresis:CB Edot:116 Edotaccent:116 Edotbelow:1EB8 Efcyrillic:424 Egrave:C8 Eharmenian:537 Ehookabove:1EBA
        Eightroman:2167 Einvertedbreve:206 Eiotifiedcyrillic:464 Elcyrillic:41B Elevenroman:216A Emacron:112 Emacronacute:1E16 Emacrongrave:1E14 Emcyrillic:41C Encyrillic:41D Endescendercyrillic:4A2
        Eng:14A Enghecyrillic:4A4 Enhookcyrillic:4C7 Eogonek:118 Eopen:190 Epsilon:395 Epsilontonos:388 Ercyrillic:420 Ereversed:18E Ereversedcyrillic:42D Escyrillic:421 Esdescendercyrillic:4AA
        Esh:1A9 Eta:397 Etarmenian:538 Etatonos:389 Eth:D0 Etilde:1EBC Etildebelow:1E1A Euro:20AC Ezh:1B7 Ezhcaron:1EE Ezhreversed:1B8 F:46 Fcircle:24BB Fdotaccent:1E1E Feharmenian:556 Feicoptic:3E4
        Fhook:191 Fitacyrillic:472 Fiveroman:2164 Fourroman:2163 G:47 Gacute:1F4 Gamma:393 Gammaafrican:194 Gangiacoptic:3EA Gbreve:11E Gcaron:1E6 Gcedilla:122 Gcircle:24BC Gcircumflex:11C
        Gcommaaccent:122 Gdot:120 Gdotaccent:120 Gecyrillic:413 Ghadarmenian:542 Ghemiddlehookcyrillic:494 Ghestrokecyrillic:492 Gheupturncyrillic:490 Ghook:193 Gimarmenian:533 Gjecyrillic:403
        Gmacron:1E20 Gsmallhook:29B Gstroke:1E4 H:48 H18533:25CF H18543:25AA H18551:25AB H22073:25A1 Haabkhasiancyrillic:4A8 Hadescendercyrillic:4B2 Hardsigncyrillic:42A Hbar:126 Hbrevebelow:1E2A
        Hcedilla:1E28 Hcircle:24BD Hcircumflex:124 Hdieresis:1E26 Hdotaccent:1E22 Hdotbelow:1E24 Hoarmenian:540 Horicoptic:3E8 I:49 IAcyrillic:42F IJ:132 IUcyrillic:42E Iacute:CD Ibreve:12C
        Icaron:1CF Icircle:24BE Icircumflex:CE Icyrillic:406 Idblgrave:208 Idieresis:CF Idieresisacute:1E2E Idieresiscyrillic:4E4 Idot:130 Idotaccent:130 Idotbelow:1ECA Iebrevecyrillic:4D6
        Iecyrillic:415 Ifraktur:2111 Igrave:CC Ihookabove:1EC8 Iicyrillic:418 Iinvertedbreve:20A Iishortcyrillic:419 Imacron:12A Imacroncyrillic:4E2 Iniarmenian:53B Iocyrillic:401 Iogonek:12E
        Iota:399 Iotaafrican:196 Iotadieresis:3AA Iotatonos:38A Istroke:197 Itilde:128 Itildebelow:1E2C Izhitsacyrillic:474 Izhitsadblgravecyrillic:476 J:4A Jaarmenian:541 Jcircle:24BF
        Jcircumflex:134 Jecyrillic:408 Jheharmenian:54B K:4B Kabashkircyrillic:4A0 Kacute:1E30 Kacyrillic:41A Kadescendercyrillic:49A Kahookcyrillic:4C3 Kappa:39A Kastrokecyrillic:49E
        Kaverticalstrokecyrillic:49C Kcaron:1E8 Kcedilla:136 Kcircle:24C0 Kcommaaccent:136 Kdotbelow:1E32 Keharmenian:554 Kenarmenian:53F Khacyrillic:425 Kheicoptic:3E6 Khook:198 Kjecyrillic:40C
        Klinebelow:1E34 Koppacyrillic:480 Koppagreek:3DE Ksicyrillic:46E L:4C LJ:1C7 Lacute:139 Lambda:39B Lcaron:13D Lcedilla:13B Lcircle:24C1 Lcircumflexbelow:1E3C Lcommaaccent:13B Ldot:13F
        Ldotaccent:13F Ldotbelow:1E36 Ldotbelowmacron:1E38 Liwnarmenian:53C Lj:1C8 Ljecyrillic:409 Llinebelow:1E3A Lslash:141 M:4D Macute:1E3E Mcircle:24C2 Mdotaccent:1E40 Mdotbelow:1E42
        Menarmenian:544 Mturned:19C Mu:39C N:4E NJ:1CA Nacute:143 Ncaron:147 Ncedilla:145 Ncircle:24C3 Ncircumflexbelow:1E4A Ncommaaccent:145 Ndotaccent:1E44 Ndotbelow:1E46 Nhookleft:19D
        Nineroman:2168 Nj:1CB Njecyrillic:40A Nlinebelow:1E48 Nowarmenian:546 Ntilde:D1 Nu:39D O:4F OE:152 Oacute:D3 Obarredcyrillic:4E8 Obarreddieresiscyrillic:4EA Obreve:14E Ocaron:1D1
        Ocenteredtilde:19F Ocircle:24C4 Ocircumflex:D4 Ocircumflexacute:1ED0 Ocircumflexdotbelow:1ED8 Ocircumflexgrave:1ED2 Ocircumflexhookabove:1ED4 Ocircumflextilde:1ED6 Ocyrillic:41E Odblacute:150
        Odblgrave:20C Odieresis:D6 Odieresiscyrillic:4E6 Odotbelow:1ECC Ograve:D2 Oharmenian:555 Ohm:2126 Ohookabove:1ECE Ohorn:1A0 Ohornacute:1EDA Ohorndotbelow:1EE2 Ohorngrave:1EDC
        Ohornhookabove:1EDE Ohorntilde:1EE0 Ohungarumlaut:150 Oi:1A2 Oinvertedbreve:20E Omacron:14C Omacronacute:1E52 Omacrongrave:1E50 Omega:2126 Omegacyrillic:460 Omegagreek:3A9
        Omegaroundcyrillic:47A Omegatitlocyrillic:47C Omegatonos:38F Omicron:39F Omicrontonos:38C Oneroman:2160 Oogonek:1EA Oogonekmacron:1EC Oopen:186 Oslash:D8 Oslashacute:1FE Ostrokeacute:1FE
        Otcyrillic:47E Otilde:D5 Otildeacute:1E4C Otildedieresis:1E4E P:50 Pacute:1E54 Pcircle:24C5 Pdotaccent:1E56 Pecyrillic:41F Peharmenian:54A Pemiddlehookcyrillic:4A6 Phi:3A6 Phook:1A4 Pi:3A0
        Piwrarmenian:553 Psi:3A8 Psicyrillic:470 Q:51 Qcircle:24C6 R:52 Raarmenian:54C Racute:154 Rcaron:158 Rcedilla:156 Rcircle:24C7 Rcommaaccent:156 Rdblgrave:210 Rdotaccent:1E58 Rdotbelow:1E5A
        Rdotbelowmacron:1E5C Reharmenian:550 Rfraktur:211C Rho:3A1 Rinvertedbreve:212 Rlinebelow:1E5E Rsmallinverted:281 Rsmallinvertedsuperior:2B6 S:53 SF010000:250C SF020000:2514 SF030000:2510
        SF040000:2518 SF050000:253C SF060000:252C SF070000:2534 SF080000:251C SF090000:2524 SF100000:2500 SF110000:2502 SF190000:2561 SF200000:2562 SF210000:2556 SF220000:2555 SF230000:2563
        SF240000:2551 SF250000:2557 SF260000:255D SF270000:255C SF280000:255B SF360000:255E SF370000:255F SF380000:255A SF390000:2554 SF400000:2569 SF410000:2566 SF420000:2560 SF430000:2550
        SF440000:256C SF450000:2567 SF460000:2568 SF470000:2564 SF480000:2565 SF490000:2559 SF500000:2558 SF510000:2552 SF520000:2553 SF530000:256B SF540000:256A Sacute:15A Sacutedotaccent:1E64
        Sampigreek:3E0 Scaron:160 Scarondotaccent:1E66 Scedilla:15E Schwa:18F Schwacyrillic:4D8 Schwadieresiscyrillic:4DA Scircle:24C8 Scircumflex:15C Scommaaccent:218 Sdotaccent:1E60 Sdotbelow:1E62
        Sdotbelowdotaccent:1E68 Seharmenian:54D Sevenroman:2166 Shaarmenian:547 Shacyrillic:428 Shchacyrillic:429 Sheicoptic:3E2 Shhacyrillic:4BA Shimacoptic:3EC Sigma:3A3 Sixroman:2165
        Softsigncyrillic:42C Stigmagreek:3DA T:54 Tau:3A4 Tbar:166 Tcaron:164 Tcedilla:162 Tcircle:24C9 Tcircumflexbelow:1E70 Tcommaaccent:162 Tdotaccent:1E6A Tdotbelow:1E6C Tecyrillic:422
        Tedescendercyrillic:4AC Tenroman:2169 Tetsecyrillic:4B4 Theta:398 Thook:1AC Thorn:DE Threeroman:2162 Tiwnarmenian:54F Tlinebelow:1E6E Toarmenian:539 Tonefive:1BC Tonesix:184 Tonetwo:1A7
        Tretroflexhook:1AE Tsecyrillic:426 Tshecyrillic:40B Twelveroman:216B Tworoman:2161 U:55 Uacute:DA Ubreve:16C Ucaron:1D3 Ucircle:24CA Ucircumflex:DB Ucircumflexbelow:1E76 Ucyrillic:423
        Udblacute:170 Udblgrave:214 Udieresis:DC Udieresisacute:1D7 Udieresisbelow:1E72 Udieresiscaron:1D9 Udieresiscyrillic:4F0 Udieresisgrave:1DB Udieresismacron:1D5 Udotbelow:1EE4 Ugrave:D9
        Uhookabove:1EE6 Uhorn:1AF Uhornacute:1EE8 Uhorndotbelow:1EF0 Uhorngrave:1EEA Uhornhookabove:1EEC Uhorntilde:1EEE Uhungarumlaut:170 Uhungarumlautcyrillic:4F2 Uinvertedbreve:216 Ukcyrillic:478
        Umacron:16A Umacroncyrillic:4EE Umacrondieresis:1E7A Uogonek:172 Upsilon:3A5 Upsilon1:3D2 Upsilonacutehooksymbolgreek:3D3 Upsilonafrican:1B1 Upsilondieresis:3AB
        Upsilondieresishooksymbolgreek:3D4 Upsilonhooksymbol:3D2 Upsilontonos:38E Uring:16E Ushortcyrillic:40E Ustraightcyrillic:4AE Ustraightstrokecyrillic:4B0 Utilde:168 Utildeacute:1E78
        Utildebelow:1E74 V:56 Vcircle:24CB Vdotbelow:1E7E Vecyrillic:412 Vewarmenian:54E Vhook:1B2 Voarmenian:548 Vtilde:1E7C W:57 Wacute:1E82 Wcircle:24CC Wcircumflex:174 Wdieresis:1E84
        Wdotaccent:1E86 Wdotbelow:1E88 Wgrave:1E80 X:58 Xcircle:24CD Xdieresis:1E8C Xdotaccent:1E8A Xeharmenian:53D Xi:39E Y:59 Yacute:DD Yatcyrillic:462 Ycircle:24CE Ycircumflex:176 Ydieresis:178
        Ydotaccent:1E8E Ydotbelow:1EF4 Yericyrillic:42B Yerudieresiscyrillic:4F8 Ygrave:1EF2 Yhook:1B3 Yhookabove:1EF6 Yiarmenian:545 Yicyrillic:407 Yiwnarmenian:552 Ytilde:1EF8 Yusbigcyrillic:46A
        Yusbigiotifiedcyrillic:46C Yuslittlecyrillic:466 Yuslittleiotifiedcyrillic:468 Z:5A Zaarmenian:536 Zacute:179 Zcaron:17D Zcircle:24CF Zcircumflex:1E90 Zdot:17B Zdotaccent:17B Zdotbelow:1E92
        Zecyrillic:417 Zedescendercyrillic:498 Zedieresiscyrillic:4DE Zeta:396 Zhearmenian:53A Zhebrevecyrillic:4C1 Zhecyrillic:416 Zhedescendercyrillic:496 Zhedieresiscyrillic:4DC Zlinebelow:1E94
        Zstroke:1B5 a:61 aacute:E1 abbreviationmarkarmenian:55F abreve:103 abreveacute:1EAF abrevecyrillic:4D1 abrevedotbelow:1EB7 abrevegrave:1EB1 abrevehookabove:1EB3 abrevetilde:1EB5 acaron:1CE
        acircle:24D0 acircumflex:E2 acircumflexacute:1EA5 acircumflexdotbelow:1EAD acircumflexgrave:1EA7 acircumflexhookabove:1EA9 acircumflextilde:1EAB acute:B4 acutebelowcmb:317 acutecmb:301
        acutecomb:301 acutelowmod:2CF acutetonecmb:341 acyrillic:430 adblgrave:201 adieresis:E4 adieresiscyrillic:4D3 adieresismacron:1DF adotbelow:1EA1 adotmacron:1E1 ae:E6 aeacute:1FD aemacron:1E3
        afii00208:2015 afii08941:20A4 afii10017:410 afii10018:411 afii10019:412 afii10020:413 afii10021:414 afii10022:415 afii10023:401 afii10024:416 afii10025:417 afii10026:418 afii10027:419
        afii10028:41A afii10029:41B afii10030:41C afii10031:41D afii10032:41E afii10033:41F afii10034:420 afii10035:421 afii10036:422 afii10037:423 afii10038:424 afii10039:425 afii10040:426
        afii10041:427 afii10042:428 afii10043:429 afii10044:42A afii10045:42B afii10046:42C afii10047:42D afii10048:42E afii10049:42F afii10050:490 afii10051:402 afii10052:403 afii10053:404
        afii10054:405 afii10055:406 afii10056:407 afii10057:408 afii10058:409 afii10059:40A afii10060:40B afii10061:40C afii10062:40E afii10065:430 afii10066:431 afii10067:432 afii10068:433
        afii10069:434 afii10070:435 afii10071:451 afii10072:436 afii10073:437 afii10074:438 afii10075:439 afii10076:43A afii10077:43B afii10078:43C afii10079:43D afii10080:43E afii10081:43F
        afii10082:440 afii10083:441 afii10084:442 afii10085:443 afii10086:444 afii10087:445 afii10088:446 afii10089:447 afii10090:448 afii10091:449 afii10092:44A afii10093:44B afii10094:44C
        afii10095:44D afii10096:44E afii10097:44F afii10098:491 afii10099:452 afii10100:453 afii10101:454 afii10102:455 afii10103:456 afii10104:457 afii10105:458 afii10106:459 afii10107:45A
        afii10108:45B afii10109:45C afii10110:45E afii10145:40F afii10146:462 afii10147:472 afii10148:474 afii10193:45F afii10194:463 afii10195:473 afii10196:475 afii10846:4D9 afii299:200E
        afii300:200F afii301:200D afii57636:20AA afii57929:2BC afii61248:2105 afii61289:2113 afii61352:2116 afii61573:202C afii61574:202D afii61575:202E afii61664:200C afii64937:2BD agrave:E0
        ahookabove:1EA3 aiecyrillic:4D5 ainvertedbreve:203 aleph:2135 allequal:224C alpha:3B1 alphatonos:3AC amacron:101 ampersand:26 angkhankhuthai:E5A angle:2220 angleleft:2329 angleright:232A
        angstrom:212B anoteleia:387 aogonek:105 aparen:249C apostrophearmenian:55A apostrophemod:2BC approaches:2250 approxequal:2248 approxequalorimage:2252 approximatelyequal:2245 arc:2312
        arighthalfring:1E9A aring:E5 aringacute:1FB aringbelow:1E01 arrowboth:2194 arrowdashdown:21E3 arrowdashleft:21E0 arrowdashright:21E2 arrowdashup:21E1 arrowdblboth:21D4 arrowdbldown:21D3
        arrowdblleft:21D0 arrowdblright:21D2 arrowdblup:21D1 arrowdown:2193 arrowdownleft:2199 arrowdownright:2198 arrowdownwhite:21E9 arrowheaddownmod:2C5 arrowheadleftmod:2C2 arrowheadrightmod:2C3
        arrowheadupmod:2C4 arrowleft:2190 arrowleftdbl:21D0 arrowleftdblstroke:21CD arrowleftoverright:21C6 arrowleftwhite:21E6 arrowright:2192 arrowrightdblstroke:21CF arrowrightheavy:279E
        arrowrightoverleft:21C4 arrowrightwhite:21E8 arrowtableft:21E4 arrowtabright:21E5 arrowup:2191 arrowupdn:2195 arrowupdnbse:21A8 arrowupdownbase:21A8 arrowupleft:2196 arrowupleftofdown:21C5
        arrowupright:2197 arrowupwhite:21E7 asciicircum:5E asciitilde:7E ascript:251 ascriptturned:252 asterisk:2A asteriskmath:2217 asterism:2042 asymptoticallyequal:2243 at:40 atilde:E3 aturned:250
        aybarmenian:561 b:62 backslash:5C bahtthai:E3F bar:7C bcircle:24D1 bdotaccent:1E03 bdotbelow:1E05 beamedsixteenthnotes:266C because:2235 becyrillic:431 benarmenian:562 beta:3B2
        betasymbolgreek:3D0 bhook:253 bilabialclick:298 blackcircle:25CF blackdiamond:25C6 blackdownpointingtriangle:25BC blackleftpointingpointer:25C4 blackleftpointingtriangle:25C0
        blacklowerlefttriangle:25E3 blacklowerrighttriangle:25E2 blackrectangle:25AC blackrightpointingpointer:25BA blackrightpointingtriangle:25B6 blacksmallsquare:25AA blacksmilingface:263B
        blacksquare:25A0 blackstar:2605 blackupperlefttriangle:25E4 blackupperrighttriangle:25E5 blackuppointingsmalltriangle:25B4 blackuppointingtriangle:25B2 blank:2423 blinebelow:1E07 block:2588
        bobaimaithai:E1A bparen:249D braceleft:7B braceright:7D bracketleft:5B bracketright:5D breve:2D8 brevebelowcmb:32E brevecmb:306 breveinvertedbelowcmb:32F breveinvertedcmb:311
        breveinverteddoublecmb:361 bridgebelowcmb:32A bridgeinvertedbelowcmb:33A brokenbar:A6 bstroke:180 btopbar:183 bullet:2022 bulletinverse:25D8 bulletoperator:2219 bullseye:25CE c:63
        caarmenian:56E cacute:107 candrabinducmb:310 capslock:21EA careof:2105 caron:2C7 caronbelowcmb:32C caroncmb:30C carriagereturn:21B5 ccaron:10D ccedilla:E7 ccedillaacute:1E09 ccircle:24D2
        ccircumflex:109 ccurl:255 cdot:10B cdotaccent:10B cedilla:B8 cedillacmb:327 cent:A2 centigrade:2103 chaarmenian:579 cheabkhasiancyrillic:4BD checkmark:2713 checyrillic:447
        chedescenderabkhasiancyrillic:4BF chedescendercyrillic:4B7 chedieresiscyrillic:4F5 cheharmenian:573 chekhakassiancyrillic:4CC cheverticalstrokecyrillic:4B9 chi:3C7 chochangthai:E0A
        chochanthai:E08 chochingthai:E09 chochoethai:E0C chook:188 circle:25CB circlemultiply:2297 circleot:2299 circleplus:2295 circlewithlefthalfblack:25D0 circlewithrighthalfblack:25D1
        circumflex:2C6 circumflexbelowcmb:32D circumflexcmb:302 clear:2327 clickalveolar:1C2 clickdental:1C0 clicklateral:1C1 clickretroflex:1C3 club:2663 clubsuitblack:2663 clubsuitwhite:2667
        coarmenian:581 colon:3A colonmonetary:20A1 colonsign:20A1 colontriangularhalfmod:2D1 colontriangularmod:2D0 comma:2C commaabovecmb:313 commaaboverightcmb:315 commaarmenian:55D
        commareversedabovecmb:314 commareversedmod:2BD commaturnedabovecmb:312 commaturnedmod:2BB compass:263C congruent:2245 contourintegral:222E control:2303 controlACK:6 controlBEL:7 controlBS:8
        controlCAN:18 controlCR:D controlDC1:11 controlDC2:12 controlDC3:13 controlDC4:14 controlDEL:7F controlDLE:10 controlEM:19 controlENQ:5 controlEOT:4 controlESC:1B controlETB:17 controlETX:3
        controlFF:C controlFS:1C controlGS:1D controlHT:9 controlLF:A controlNAK:15 controlRS:1E controlSI:F controlSO:E controlSOT:2 controlSTX:1 controlSUB:1A controlSYN:16 controlUS:1F controlVT:B
        copyright:A9 cparen:249E cruzeiro:20A2 cstretched:297 curlyand:22CF curlyor:22CE currency:A4 d:64 daarmenian:564 dagger:2020 daggerdbl:2021 dasiapneumatacyrilliccmb:485
        dblarchinvertedbelowcmb:32B dblarrowleft:21D4 dblarrowright:21D2 dblgravecmb:30F dblintegral:222C dbllowline:2017 dbllowlinecmb:333 dbloverlinecmb:33F dblprimemod:2BA dblverticalbar:2016
        dblverticallineabovecmb:30E dcaron:10F dcedilla:1E11 dcircle:24D3 dcircumflexbelow:1E13 dcroat:111 ddotaccent:1E0B ddotbelow:1E0D decyrillic:434 degree:B0 deicoptic:3EF deleteleft:232B
        deleteright:2326 delta:3B4 deltaturned:18D dezh:2A4 dhook:257 dialytikatonos:385 dialytikatonoscmb:344 diamond:2666 diamondsuitwhite:2662 dieresis:A8 dieresisbelowcmb:324 dieresiscmb:308
        dieresistonos:385 divide:F7 divides:2223 divisionslash:2215 djecyrillic:452 dkshade:2593 dlinebelow:1E0F dmacron:111 dnblock:2584 dochadathai:E0E dodekthai:E14 dollar:24 dong:20AB
        dotaccent:2D9 dotaccentcmb:307 dotbelowcmb:323 dotbelowcomb:323 dotlessi:131 dotlessj:237 dotlessjstrokehook:284 dotmath:22C5 dottedcircle:25CC downtackbelowcmb:31E downtackmod:2D5
        dparen:249F dtail:256 dtopbar:18C dz:1F3 dzaltone:2A3 dzcaron:1C6 dzcurl:2A5 dzeabkhasiancyrillic:4E1 dzecyrillic:455 dzhecyrillic:45F e:65 eacute:E9 earth:2641 ebreve:115 ecaron:11B
        ecedillabreve:1E1D echarmenian:565 echyiwnarmenian:587 ecircle:24D4 ecircumflex:EA ecircumflexacute:1EBF ecircumflexbelow:1E19 ecircumflexdotbelow:1EC7 ecircumflexgrave:1EC1
        ecircumflexhookabove:1EC3 ecircumflextilde:1EC5 ecyrillic:454 edblgrave:205 edieresis:EB edot:117 edotaccent:117 edotbelow:1EB9 efcyrillic:444 egrave:E8 eharmenian:567 ehookabove:1EBB
        eight:38 eightcircle:2467 eightcircleinversesansserif:2791 eighteencircle:2471 eighteenparen:2485 eighteenperiod:2499 eighthnotebeamed:266B eightinferior:2088 eightoldstyle:38 eightparen:247B
        eightperiod:248F eightroman:2177 eightsuperior:2078 eightthai:E58 einvertedbreve:207 eiotifiedcyrillic:465 elcyrillic:43B element:2208 elevencircle:246A elevenparen:247E elevenperiod:2492
        elevenroman:217A ellipsis:2026 ellipsisvertical:22EE emacron:113 emacronacute:1E17 emacrongrave:1E15 emcyrillic:43C emdash:2014 emphasismarkarmenian:55B emptyset:2205 encyrillic:43D
        endash:2013 endescendercyrillic:4A3 eng:14B enghecyrillic:4A5 enhookcyrillic:4C8 enspace:2002 eogonek:119 eopen:25B eopenclosed:29A eopenreversed:25C eopenreversedclosed:25E
        eopenreversedhook:25D eparen:24A0 epsilon:3B5 epsilontonos:3AD equal:3D equalsuperior:207C equivalence:2261 ercyrillic:440 ereversed:258 ereversedcyrillic:44D escyrillic:441
        esdescendercyrillic:4AB esh:283 eshcurl:286 eshreversedloop:1AA eshsquatreversed:285 estimated:212E eta:3B7 etarmenian:568 etatonos:3AE eth:F0 etilde:1EBD etildebelow:1E1B eturned:1DD
        euro:20AC exclam:21 exclamarmenian:55C exclamdbl:203C exclamdown:A1 existential:2203 ezh:292 ezhcaron:1EF ezhcurl:293 ezhreversed:1B9 ezhtail:1BA f:66 fahrenheit:2109 fcircle:24D5
        fdotaccent:1E1F feharmenian:586 feicoptic:3E5 female:2640 ff:FB00 ffi:FB03 ffl:FB04 fi:FB01 fifteencircle:246E fifteenparen:2482 fifteenperiod:2496 figuredash:2012 filledbox:25A0
        filledrect:25AC firsttonechinese:2C9 fisheye:25C9 fitacyrillic:473 five:35 fivecircle:2464 fivecircleinversesansserif:278E fiveeighths:215D fiveinferior:2085 fiveoldstyle:35 fiveparen:2478
        fiveperiod:248C fiveroman:2174 fivesuperior:2075 fivethai:E55 fl:FB02 florin:192 fofanthai:E1F fofathai:E1D fongmanthai:E4F forall:2200 four:34 fourcircle:2463 fourcircleinversesansserif:278D
        fourinferior:2084 fouroldstyle:34 fourparen:2477 fourperiod:248B fourroman:2173 foursuperior:2074 fourteencircle:246D fourteenparen:2481 fourteenperiod:2495 fourthai:E54 fourthtonechinese:2CB
        fparen:24A1 fraction:2044 franc:20A3 g:67 gacute:1F5 gamma:3B3 gammalatinsmall:263 gammasuperior:2E0 gangiacoptic:3EB gbreve:11F gcaron:1E7 gcedilla:123 gcircle:24D6 gcircumflex:11D
        gcommaaccent:123 gdot:121 gdotaccent:121 gecyrillic:433 geometricallyequal:2251 germandbls:DF ghadarmenian:572 ghemiddlehookcyrillic:495 ghestrokecyrillic:493 gheupturncyrillic:491 ghook:260
        gimarmenian:563 gjecyrillic:453 glottalinvertedstroke:1BE glottalstop:294 glottalstopinverted:296 glottalstopmod:2C0 glottalstopreversed:295 glottalstopreversedmod:2C1
        glottalstopreversedsuperior:2E4 glottalstopstroke:2A1 glottalstopstrokereversed:2A2 gmacron:1E21 gparen:24A2 gradient:2207 grave:60 gravebelowcmb:316 gravecmb:300 gravecomb:300
        gravelowmod:2CE gravetonecmb:340 greater:3E greaterequal:2265 greaterequalorless:22DB greaterorequivalent:2273 greaterorless:2277 greateroverequal:2267 gscript:261 gstroke:1E5
        guillemotleft:AB guillemotright:BB guilsinglleft:2039 guilsinglright:203A h:68 haabkhasiancyrillic:4A9 hadescendercyrillic:4B3 hardsigncyrillic:44A harpoonleftbarbup:21BC
        harpoonrightbarbup:21C0 hbar:127 hbrevebelow:1E2B hcedilla:1E29 hcircle:24D7 hcircumflex:125 hdieresis:1E27 hdotaccent:1E23 hdotbelow:1E25 heart:2665 heartsuitblack:2665 heartsuitwhite:2661
        henghook:267 hhook:266 hhooksuperior:2B1 hlinebelow:1E96 hoarmenian:570 hohipthai:E2B honokhukthai:E2E hookabovecomb:309 hookcmb:309 hookpalatalizedbelowcmb:321 hookretroflexbelowcmb:322
        horicoptic:3E9 horizontalbar:2015 horncmb:31B hotsprings:2668 house:2302 hparen:24A3 hsuperior:2B0 hturned:265 hungarumlaut:2DD hungarumlautcmb:30B hv:195 hyphen:2D hyphentwo:2010 i:69
        iacute:ED iacyrillic:44F ibreve:12D icaron:1D0 icircle:24D8 icircumflex:EE icyrillic:456 idblgrave:209 idieresis:EF idieresisacute:1E2F idieresiscyrillic:4E5 idotbelow:1ECB
        iebrevecyrillic:4D7 iecyrillic:435 igrave:EC ihookabove:1EC9 iicyrillic:438 iinvertedbreve:20B iishortcyrillic:439 ij:133 ilde:2DC imacron:12B imacroncyrillic:4E3
        imageorapproximatelyequal:2253 increment:2206 infinity:221E iniarmenian:56B integral:222B integralbottom:2321 integralbt:2321 integraltop:2320 integraltp:2320 intersection:2229 invbullet:25D8
        invcircle:25D9 invsmileface:263B iocyrillic:451 iogonek:12F iota:3B9 iotadieresis:3CA iotadieresistonos:390 iotalatin:269 iotatonos:3AF iparen:24A4 istroke:268 itilde:129 itildebelow:1E2D
        iucyrillic:44E izhitsacyrillic:475 izhitsadblgravecyrillic:477 j:6A jaarmenian:571 jcaron:1F0 jcircle:24D9 jcircumflex:135 jcrossedtail:29D jdotlessstroke:25F jecyrillic:458 jheharmenian:57B
        jparen:24A5 jsuperior:2B2 k:6B kabashkircyrillic:4A1 kacute:1E31 kacyrillic:43A kadescendercyrillic:49B kahookcyrillic:4C4 kappa:3BA kappasymbolgreek:3F0 kastrokecyrillic:49F
        kaverticalstrokecyrillic:49D kcaron:1E9 kcedilla:137 kcircle:24DA kcommaaccent:137 kdotbelow:1E33 keharmenian:584 kenarmenian:56F kgreenlandic:138 khacyrillic:445 kheicoptic:3E7
        khokhaithai:E02 khokhonthai:E05 khokhuatthai:E03 khokhwaithai:E04 khomutthai:E5B khook:199 khorakhangthai:E06 kjecyrillic:45C klinebelow:1E35 kokaithai:E01 koppacyrillic:481 koroniscmb:343
        kparen:24A6 ksicyrillic:46F kturned:29E l:6C lacute:13A lakkhangyaothai:E45 lambda:3BB lambdastroke:19B largecircle:25EF lbar:19A lbelt:26C lcaron:13E lcedilla:13C lcircle:24DB
        lcircumflexbelow:1E3D lcommaaccent:13C ldot:140 ldotaccent:140 ldotbelow:1E37 ldotbelowmacron:1E39 leftangleabovecmb:31A lefttackbelowcmb:318 less:3C lessequal:2264 lessequalorgreater:22DA
        lessorequivalent:2272 lessorgreater:2276 lessoverequal:2266 lezh:26E lfblock:258C lhookretroflex:26D lira:20A4 liwnarmenian:56C lj:1C9 ljecyrillic:459 llinebelow:1E3B lmiddletilde:26B
        lochulathai:E2C logicaland:2227 logicalnot:AC logicalnotreversed:2310 logicalor:2228 lolingthai:E25 longs:17F lowlinecmb:332 lozenge:25CA lparen:24A7 lslash:142 lsquare:2113 ltshade:2591
        luthai:E26 m:6D macron:AF macronbelowcmb:331 macroncmb:304 macronlowmod:2CD macute:1E3F maichattawathai:E4B maiekthai:E48 maihanakatthai:E31 maitaikhuthai:E47 maithothai:E49 maitrithai:E4A
        maiyamokthai:E46 male:2642 mars:2642 mcircle:24DC mdotaccent:1E41 mdotbelow:1E43 menarmenian:574 mhook:271 middot:B7 minus:2212 minusbelowcmb:320 minuscircle:2296 minusmod:2D7 minusplus:2213
        minute:2032 mlonglegturned:270 momathai:E21 mparen:24A8 mturned:26F mu:B5 mu1:B5 muchgreater:226B muchless:226A mugreek:3BC multiply:D7 musicalnote:266A musicalnotedbl:266B musicflatsign:266D
        musicsharpsign:266F n:6E nabla:2207 nacute:144 napostrophe:149 nbspace:A0 ncaron:148 ncedilla:146 ncircle:24DD ncircumflexbelow:1E4B ncommaaccent:146 ndotaccent:1E45 ndotbelow:1E47
        newsheqelsign:20AA ngonguthai:E07 nhookleft:272 nhookretroflex:273 nikhahitthai:E4D nine:39 ninecircle:2468 ninecircleinversesansserif:2792 nineinferior:2089 nineoldstyle:39 nineparen:247C
        nineperiod:2490 nineroman:2178 ninesuperior:2079 nineteencircle:2472 nineteenparen:2486 nineteenperiod:249A ninethai:E59 nj:1CC njecyrillic:45A nlegrightlong:19E nlinebelow:1E49
        nonbreakingspace:A0 nonenthai:E13 nonuthai:E19 notcontains:220C notelement:2209 notelementof:2209 notequal:2260 notgreater:226F notgreaternorequal:2271 notgreaternorless:2279
        notidentical:2262 notless:226E notlessnorequal:2270 notparallel:2226 notprecedes:2280 notsubset:2284 notsucceeds:2281 notsuperset:2285 nowarmenian:576 nparen:24A9 nsuperior:207F ntilde:F1
        nu:3BD numbersign:23 numeralsigngreek:374 numeralsignlowergreek:375 numero:2116 o:6F oacute:F3 oangthai:E2D obarred:275 obarredcyrillic:4E9 obarreddieresiscyrillic:4EB obreve:14F ocaron:1D2
        ocircle:24DE ocircumflex:F4 ocircumflexacute:1ED1 ocircumflexdotbelow:1ED9 ocircumflexgrave:1ED3 ocircumflexhookabove:1ED5 ocircumflextilde:1ED7 ocyrillic:43E odblacute:151 odblgrave:20D
        odieresis:F6 odieresiscyrillic:4E7 odotbelow:1ECD oe:153 ogonek:2DB ogonekcmb:328 ograve:F2 oharmenian:585 ohookabove:1ECF ohorn:1A1 ohornacute:1EDB ohorndotbelow:1EE3 ohorngrave:1EDD
        ohornhookabove:1EDF ohorntilde:1EE1 ohungarumlaut:151 oi:1A3 oinvertedbreve:20F omacron:14D omacronacute:1E53 omacrongrave:1E51 omega:3C9 omega1:3D6 omegacyrillic:461 omegalatinclosed:277
        omegaroundcyrillic:47B omegatitlocyrillic:47D omegatonos:3CE omicron:3BF omicrontonos:3CC one:31 onecircle:2460 onecircleinversesansserif:278A onedotenleader:2024 oneeighth:215B onehalf:BD
        oneinferior:2081 oneoldstyle:31 oneparen:2474 oneperiod:2488 onequarter:BC oneroman:2170 onesuperior:B9 onethai:E51 onethird:2153 oogonek:1EB oogonekmacron:1ED oopen:254 oparen:24AA
        openbullet:25E6 option:2325 ordfeminine:AA ordmasculine:BA orthogonal:221F oslash:F8 oslashacute:1FF ostrokeacute:1FF otcyrillic:47F otilde:F5 otildeacute:1E4D otildedieresis:1E4F
        overline:203E overlinecmb:305 overscore:AF p:70 pacute:1E55 pagedown:21DF pageup:21DE paiyannoithai:E2F palatalizationcyrilliccmb:484 palochkacyrillic:4C0 paragraph:B6 parallel:2225
        parenleft:28 parenleftinferior:208D parenleftsuperior:207D parenright:29 parenrightinferior:208E parenrightsuperior:207E partialdiff:2202 pcircle:24DF pdotaccent:1E57 pecyrillic:43F
        peharmenian:57A pemiddlehookcyrillic:4A7 percent:25 period:2E periodarmenian:589 periodcentered:B7 perispomenigreekcmb:342 perpendicular:22A5 perthousand:2030 peseta:20A7 phi:3C6 phi1:3D5
        philatin:278 phinthuthai:E3A phisymbolgreek:3D5 phook:1A5 phophanthai:E1E phophungthai:E1C phosamphaothai:E20 pi:3C0 pisymbolgreek:3D6 piwrarmenian:583 plus:2B plusbelowcmb:31F
        pluscircle:2295 plusminus:B1 plusmod:2D6 plussuperior:207A pointingindexdownwhite:261F pointingindexleftwhite:261C pointingindexrightwhite:261E pointingindexupwhite:261D poplathai:E1B
        pparen:24AB precedes:227A prescription:211E primemod:2B9 primereversed:2035 product:220F projective:2305 propellor:2318 propersubset:2282 propersuperset:2283 proportion:2237 proportional:221D
        psi:3C8 psicyrillic:471 psilipneumatacyrilliccmb:486 q:71 qcircle:24E0 qhook:2A0 qparen:24AC quarternote:2669 question:3F questionarmenian:55E questiondown:BF questiongreek:37E quotedbl:22
        quotedblbase:201E quotedblleft:201C quotedblright:201D quoteleft:2018 quoteleftreversed:201B quotereversed:201B quoteright:2019 quoterightn:149 quotesinglbase:201A quotesingle:27 r:72
        raarmenian:57C racute:155 radical:221A ramshorn:264 ratio:2236 rcaron:159 rcedilla:157 rcircle:24E1 rcommaaccent:157 rdblgrave:211 rdotaccent:1E59 rdotbelow:1E5B rdotbelowmacron:1E5D
        referencemark:203B reflexsubset:2286 reflexsuperset:2287 registered:AE reharmenian:580 reversedtilde:223D revlogicalnot:2310 rfishhook:27E rfishhookreversed:27F rho:3C1 rhook:27D
        rhookturned:27B rhookturnedsuperior:2B5 rhosymbolgreek:3F1 rhotichookmod:2DE rightangle:221F righttackbelowcmb:319 righttriangle:22BF ring:2DA ringbelowcmb:325 ringcmb:30A ringhalfleft:2BF
        ringhalfleftarmenian:559 ringhalfleftbelowcmb:31C ringhalfleftcentered:2D3 ringhalfright:2BE ringhalfrightbelowcmb:339 ringhalfrightcentered:2D2 rinvertedbreve:213 rlinebelow:1E5F
        rlongleg:27C rlonglegturned:27A roruathai:E23 rparen:24AD rtblock:2590 rturned:279 rturnedsuperior:2B4 ruthai:E24 s:73 sacute:15B sacutedotaccent:1E65 saraaathai:E32 saraaethai:E41
        saraaimaimalaithai:E44 saraaimaimuanthai:E43 saraamthai:E33 saraathai:E30 saraethai:E40 saraiithai:E35 saraithai:E34 saraothai:E42 saraueethai:E37 sarauethai:E36 sarauthai:E38 sarauuthai:E39
        scaron:161 scarondotaccent:1E67 scedilla:15F schwa:259 schwacyrillic:4D9 schwadieresiscyrillic:4DB schwahook:25A scircle:24E2 scircumflex:15D scommaaccent:219 sdotaccent:1E61 sdotbelow:1E63
        sdotbelowdotaccent:1E69 seagullbelowcmb:33C second:2033 secondtonechinese:2CA section:A7 seharmenian:57D semicolon:3B seven:37 sevencircle:2466 sevencircleinversesansserif:2790
        seveneighths:215E seveninferior:2087 sevenoldstyle:37 sevenparen:247A sevenperiod:248E sevenroman:2176 sevensuperior:2077 seventeencircle:2470 seventeenparen:2484 seventeenperiod:2498
        seventhai:E57 sfthyphen:AD shaarmenian:577 shacyrillic:448 shade:2592 shadedark:2593 shadelight:2591 shademedium:2592 shchacyrillic:449 sheicoptic:3E3 sheqel:20AA sheqelhebrew:20AA
        shhacyrillic:4BB shimacoptic:3ED shook:282 sigma:3C3 sigma1:3C2 sigmafinal:3C2 sigmalunatesymbolgreek:3F2 similar:223C six:36 sixcircle:2465 sixcircleinversesansserif:278F sixinferior:2086
        sixoldstyle:36 sixparen:2479 sixperiod:248D sixroman:2175 sixsuperior:2076 sixteencircle:246F sixteenparen:2483 sixteenperiod:2497 sixthai:E56 slash:2F slong:17F slongdotaccent:1E9B
        smileface:263A softhyphen:AD softsigncyrillic:44C soliduslongoverlaycmb:338 solidusshortoverlaycmb:337 sorusithai:E29 sosalathai:E28 sosothai:E0B sosuathai:E2A space:20 spacehackarabic:20
        spade:2660 spadesuitblack:2660 spadesuitwhite:2664 sparen:24AE squarebelowcmb:33B squarediagonalcrosshatchfill:25A9 squarehorizontalfill:25A4 squareorthogonalcrosshatchfill:25A6
        squareupperlefttolowerrightfill:25A7 squareupperrighttolowerleftfill:25A8 squareverticalfill:25A5 squarewhitewithsmallblack:25A3 sterling:A3 strokelongoverlaycmb:336 strokeshortoverlaycmb:335
        subset:2282 subsetnotequal:228A subsetorequal:2286 succeeds:227B suchthat:220B summation:2211 sun:263C superset:2283 supersetnotequal:228B supersetorequal:2287 t:74 tackdown:22A4
        tackleft:22A3 tau:3C4 tbar:167 tcaron:165 tccurl:2A8 tcedilla:163 tcircle:24E3 tcircumflexbelow:1E71 tcommaaccent:163 tdieresis:1E97 tdotaccent:1E6B tdotbelow:1E6D tecyrillic:442
        tedescendercyrillic:4AD telephone:2121 telephoneblack:260E tencircle:2469 tenparen:247D tenperiod:2491 tenroman:2179 tesh:2A7 tetsecyrillic:4B5 thanthakhatthai:E4C thereexists:2203
        therefore:2234 theta:3B8 theta1:3D1 thetasymbolgreek:3D1 thirteencircle:246C thirteenparen:2480 thirteenperiod:2494 thonangmonthothai:E11 thook:1AD thophuthaothai:E12 thorn:FE
        thothahanthai:E17 thothanthai:E10 thothongthai:E18 thothungthai:E16 thousandcyrillic:482 three:33 threecircle:2462 threecircleinversesansserif:278C threeeighths:215C threeinferior:2083
        threeoldstyle:33 threeparen:2476 threeperiod:248A threequarters:BE threeroman:2172 threesuperior:B3 threethai:E53 tilde:2DC tildebelowcmb:330 tildecmb:303 tildecomb:303 tildedoublecmb:360
        tildeoperator:223C tildeoverlaycmb:334 tildeverticalcmb:33E timescircle:2297 titlocyrilliccmb:483 tiwnarmenian:57F tlinebelow:1E6F toarmenian:569 tonebarextrahighmod:2E5
        tonebarextralowmod:2E9 tonebarhighmod:2E6 tonebarlowmod:2E8 tonebarmidmod:2E7 tonefive:1BD tonesix:185 tonetwo:1A8 tonos:384 topatakthai:E0F totaothai:E15 tpalatalhook:1AB tparen:24AF
        trademark:2122 tretroflexhook:288 triagdn:25BC triaglf:25C4 triagrt:25BA triagup:25B2 ts:2A6 tsecyrillic:446 tshecyrillic:45B tturned:287 twelvecircle:246B twelveparen:247F twelveperiod:2493
        twelveroman:217B twentycircle:2473 twentyparen:2487 twentyperiod:249B two:32 twocircle:2461 twocircleinversesansserif:278B twodotenleader:2025 twodotleader:2025 twoinferior:2082
        twooldstyle:32 twoparen:2475 twoperiod:2489 tworoman:2171 twostroke:1BB twosuperior:B2 twothai:E52 twothirds:2154 u:75 uacute:FA ubar:289 ubreve:16D ucaron:1D4 ucircle:24E4 ucircumflex:FB
        ucircumflexbelow:1E77 ucyrillic:443 udblacute:171 udblgrave:215 udieresis:FC udieresisacute:1D8 udieresisbelow:1E73 udieresiscaron:1DA udieresiscyrillic:4F1 udieresisgrave:1DC
        udieresismacron:1D6 udotbelow:1EE5 ugrave:F9 uhookabove:1EE7 uhorn:1B0 uhornacute:1EE9 uhorndotbelow:1EF1 uhorngrave:1EEB uhornhookabove:1EED uhorntilde:1EEF uhungarumlaut:171
        uhungarumlautcyrillic:4F3 uinvertedbreve:217 ukcyrillic:479 umacron:16B umacroncyrillic:4EF umacrondieresis:1E7B underscore:5F underscoredbl:2017 union:222A universal:2200 uogonek:173
        uparen:24B0 upblock:2580 upsilon:3C5 upsilondieresis:3CB upsilondieresistonos:3B0 upsilonlatin:28A upsilontonos:3CD uptackbelowcmb:31D uptackmod:2D4 uring:16F ushortcyrillic:45E
        ustraightcyrillic:4AF ustraightstrokecyrillic:4B1 utilde:169 utildeacute:1E79 utildebelow:1E75 v:76 vcircle:24E5 vdotbelow:1E7F vecyrillic:432 venus:2640 verticalbar:7C
        verticallineabovecmb:30D verticallinebelowcmb:329 verticallinelowmod:2CC verticallinemod:2C8 vewarmenian:57E vhook:28B voarmenian:578 vparen:24B1 vtilde:1E7D vturned:28C w:77 wacute:1E83
        wcircle:24E6 wcircumflex:175 wdieresis:1E85 wdotaccent:1E87 wdotbelow:1E89 weierstrass:2118 wgrave:1E81 whitebullet:25E6 whitecircle:25CB whitecircleinverse:25D9 whitediamond:25C7
        whitediamondcontainingblacksmalldiamond:25C8 whitedownpointingsmalltriangle:25BF whitedownpointingtriangle:25BD whiteleftpointingsmalltriangle:25C3 whiteleftpointingtriangle:25C1
        whiterightpointingsmalltriangle:25B9 whiterightpointingtriangle:25B7 whitesmallsquare:25AB whitesmilingface:263A whitesquare:25A1 whitestar:2606 whitetelephone:260F
        whiteuppointingsmalltriangle:25B5 whiteuppointingtriangle:25B3 won:20A9 wowaenthai:E27 wparen:24B2 wring:1E98 wsuperior:2B7 wturned:28D wynn:1BF x:78 xabovecmb:33D xcircle:24E7 xdieresis:1E8D
        xdotaccent:1E8B xeharmenian:56D xi:3BE xparen:24B3 xsuperior:2E3 y:79 yacute:FD yamakkanthai:E4E yatcyrillic:463 ycircle:24E8 ycircumflex:177 ydieresis:FF ydotaccent:1E8F ydotbelow:1EF5
        yen:A5 yericyrillic:44B yerudieresiscyrillic:4F9 ygrave:1EF3 yhook:1B4 yhookabove:1EF7 yiarmenian:575 yicyrillic:457 yinyang:262F yiwnarmenian:582 yotgreek:3F3 yoyakthai:E22 yoyingthai:E0D
        yparen:24B4 ypogegrammeni:37A ypogegrammenigreekcmb:345 yr:1A6 yring:1E99 ysuperior:2B8 ytilde:1EF9 yturned:28E yusbigcyrillic:46B yusbigiotifiedcyrillic:46D yuslittlecyrillic:467
        yuslittleiotifiedcyrillic:469 z:7A zaarmenian:566 zacute:17A zcaron:17E zcircle:24E9 zcircumflex:1E91 zcurl:291 zdot:17C zdotaccent:17C zdotbelow:1E93 zecyrillic:437 zedescendercyrillic:499
        zedieresiscyrillic:4DF zero:30 zeroinferior:2080 zerooldstyle:30 zerosuperior:2070 zerothai:E50 zerowidthnonjoiner:200C zerowidthspace:200B zeta:3B6 zhearmenian:56A zhebrevecyrillic:4C2
        zhecyrillic:436 zhedescendercyrillic:497 zhedieresiscyrillic:4DD zlinebelow:1E95 zparen:24B5 zretroflexhook:290 zstroke:1B6
        """

    /// ZapfDingbats names.
    static let dingbats = """
        a1:2701 a2:2702 a3:2704 a4:260E a5:2706 a6:271D a7:271E a8:271F a9:2720 a10:2721 a11:261B a12:261E a13:270C a14:270D a15:270E a16:270F a17:2711 a18:2712 a19:2713 a20:2714 a21:2715 a22:2716
        a23:2717 a24:2718 a25:2719 a26:271A a27:271B a28:271C a29:2722 a30:2723 a31:2724 a32:2725 a33:2726 a34:2727 a35:2605 a36:2729 a37:272A a38:272B a39:272C a40:272D a41:272E a42:272F a43:2730
        a44:2731 a45:2732 a46:2733 a47:2734 a48:2735 a49:2736 a50:2737 a51:2738 a52:2739 a53:273A a54:273B a55:273C a56:273D a57:273E a58:273F a59:2740 a60:2741 a61:2742 a62:2743 a63:2744 a64:2745
        a65:2746 a66:2747 a67:2748 a68:2749 a69:274A a70:274B a71:25CF a72:274D a73:25A0 a74:274F a75:2751 a76:25B2 a77:25BC a78:25C6 a79:2756 a81:25D7 a82:2758 a83:2759 a84:275A a85:276F a86:2771
        a87:2772 a88:2773 a89:2768 a90:2769 a91:276C a92:276D a93:276A a94:276B a95:2774 a96:2775 a97:275B a98:275C a99:275D a100:275E a101:2761 a102:2762 a103:2763 a104:2764 a105:2710 a106:2765
        a107:2766 a108:2767 a109:2660 a110:2665 a111:2666 a112:2663 a117:2709 a118:2708 a119:2707 a120:2460 a121:2461 a122:2462 a123:2463 a124:2464 a125:2465 a126:2466 a127:2467 a128:2468 a129:2469
        a130:2776 a131:2777 a132:2778 a133:2779 a134:277A a135:277B a136:277C a137:277D a138:277E a139:277F a140:2780 a141:2781 a142:2782 a143:2783 a144:2784 a145:2785 a146:2786 a147:2787 a148:2788
        a149:2789 a150:278A a151:278B a152:278C a153:278D a154:278E a155:278F a156:2790 a157:2791 a158:2792 a159:2793 a160:2794 a161:2192 a162:27A3 a163:2194 a164:2195 a165:2799 a166:279B a167:279C
        a168:279D a169:279E a170:279F a171:27A0 a172:27A1 a173:27A2 a174:27A4 a175:27A5 a176:27A6 a177:27A7 a178:27A8 a179:27A9 a180:27AB a181:27AD a182:27AF a183:27B2 a184:27B3 a185:27B5 a186:27B8
        a187:27BA a188:27BB a189:27BC a190:27BD a191:27BE a192:279A a193:27AA a194:27B6 a195:27B9 a196:2798 a197:27B4 a198:27B7 a199:27AC a200:27AE a201:27B1 a202:2703 a203:2750 a204:2752 a205:276E
        a206:2770
        """

    /// 256 glyph names of WinAnsiEncoding; "-" is empty.
    static let winAnsi = """
        - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - space exclam quotedbl numbersign dollar percent ampersand quotesingle parenleft parenright asterisk plus comma hyphen period
        slash zero one two three four five six seven eight nine colon semicolon less equal greater question at A B C D E F G H I J K L M N O P Q R S T U V W X Y Z bracketleft backslash bracketright
        asciicircum underscore grave a b c d e f g h i j k l m n o p q r s t u v w x y z braceleft bar braceright asciitilde bullet Euro bullet quotesinglbase florin quotedblbase ellipsis dagger
        daggerdbl circumflex perthousand Scaron guilsinglleft OE bullet Zcaron bullet bullet quoteleft quoteright quotedblleft quotedblright bullet endash emdash tilde trademark scaron guilsinglright
        oe bullet zcaron Ydieresis space exclamdown cent sterling currency yen brokenbar section dieresis copyright ordfeminine guillemotleft logicalnot hyphen registered macron degree plusminus
        twosuperior threesuperior acute mu paragraph periodcentered cedilla onesuperior ordmasculine guillemotright onequarter onehalf threequarters questiondown Agrave Aacute Acircumflex Atilde
        Adieresis Aring AE Ccedilla Egrave Eacute Ecircumflex Edieresis Igrave Iacute Icircumflex Idieresis Eth Ntilde Ograve Oacute Ocircumflex Otilde Odieresis multiply Oslash Ugrave Uacute
        Ucircumflex Udieresis Yacute Thorn germandbls agrave aacute acircumflex atilde adieresis aring ae ccedilla egrave eacute ecircumflex edieresis igrave iacute icircumflex idieresis eth ntilde
        ograve oacute ocircumflex otilde odieresis divide oslash ugrave uacute ucircumflex udieresis yacute thorn ydieresis
        """

    /// 256 glyph names of MacRomanEncoding; "-" is empty.
    static let macRoman = """
        - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - space exclam quotedbl numbersign dollar percent ampersand quotesingle parenleft parenright asterisk plus comma hyphen period
        slash zero one two three four five six seven eight nine colon semicolon less equal greater question at A B C D E F G H I J K L M N O P Q R S T U V W X Y Z bracketleft backslash bracketright
        asciicircum underscore grave a b c d e f g h i j k l m n o p q r s t u v w x y z braceleft bar braceright asciitilde - Adieresis Aring Ccedilla Eacute Ntilde Odieresis Udieresis aacute agrave
        acircumflex adieresis atilde aring ccedilla eacute egrave ecircumflex edieresis iacute igrave icircumflex idieresis ntilde oacute ograve ocircumflex odieresis otilde uacute ugrave ucircumflex
        udieresis dagger degree cent sterling section bullet paragraph germandbls registered copyright trademark acute dieresis - AE Oslash - plusminus - - yen mu - - - - - ordfeminine ordmasculine -
        ae oslash questiondown exclamdown logicalnot - florin - - guillemotleft guillemotright ellipsis space Agrave Atilde Otilde OE oe endash emdash quotedblleft quotedblright quoteleft quoteright
        divide - ydieresis Ydieresis fraction currency guilsinglleft guilsinglright fi fl daggerdbl periodcentered quotesinglbase quotedblbase perthousand Acircumflex Ecircumflex Aacute Edieresis
        Egrave Iacute Icircumflex Idieresis Igrave Oacute Ocircumflex - Ograve Uacute Ucircumflex Ugrave dotlessi circumflex tilde macron breve dotaccent ring cedilla hungarumlaut ogonek caron
        """

    /// 256 glyph names of StandardEncoding; "-" is empty.
    static let standard = """
        - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - space exclam quotedbl numbersign dollar percent ampersand quoteright parenleft parenright asterisk plus comma hyphen period
        slash zero one two three four five six seven eight nine colon semicolon less equal greater question at A B C D E F G H I J K L M N O P Q R S T U V W X Y Z bracketleft backslash bracketright
        asciicircum underscore quoteleft a b c d e f g h i j k l m n o p q r s t u v w x y z braceleft bar braceright asciitilde - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -
        exclamdown cent sterling fraction yen florin section currency quotesingle quotedblleft guillemotleft guilsinglleft guilsinglright fi fl - endash dagger daggerdbl periodcentered - paragraph
        bullet quotesinglbase quotedblbase quotedblright guillemotright ellipsis perthousand - questiondown - grave acute circumflex tilde macron breve dotaccent dieresis - ring cedilla -
        hungarumlaut ogonek caron emdash - - - - - - - - - - - - - - - - AE - ordfeminine - - - - Lslash Oslash OE ordmasculine - - - - - ae - - - dotlessi - - lslash oslash oe germandbls - - - -
        """

    /// 256 glyph names of SymbolEncoding; "-" is empty.
    static let symbol = """
        - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - space exclam universal numbersign existential percent ampersand suchthat parenleft parenright asteriskmath plus comma minus
        period slash zero one two three four five six seven eight nine colon semicolon less equal greater question congruent Alpha Beta Chi Delta Epsilon Phi Gamma Eta Iota theta1 Kappa Lambda Mu Nu
        Omicron Pi Theta Rho Sigma Tau Upsilon sigma1 Omega Xi Psi Zeta bracketleft therefore bracketright perpendicular underscore radicalex alpha beta chi delta epsilon phi gamma eta iota phi1
        kappa lambda mu nu omicron pi theta rho sigma tau upsilon omega1 omega xi psi zeta braceleft bar braceright similar - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - Euro
        Upsilon1 minute lessequal fraction infinity florin club diamond heart spade arrowboth arrowleft arrowup arrowright arrowdown degree plusminus second greaterequal multiply proportional
        partialdiff bullet divide notequal equivalence approxequal ellipsis arrowvertex arrowhorizex carriagereturn aleph Ifraktur Rfraktur weierstrass circlemultiply circleplus emptyset intersection
        union propersuperset reflexsuperset notsubset propersubset reflexsubset element notelement angle gradient registerserif copyrightserif trademarkserif product radical dotmath logicalnot
        logicaland logicalor arrowdblboth arrowdblleft arrowdblup arrowdblright arrowdbldown lozenge angleleft registersans copyrightsans trademarksans summation parenlefttp parenleftex parenleftbt
        bracketlefttp bracketleftex bracketleftbt bracelefttp braceleftmid braceleftbt braceex - angleright integral integraltp integralex integralbt parenrighttp parenrightex parenrightbt
        bracketrighttp bracketrightex bracketrightbt bracerighttp bracerightmid bracerightbt -
        """

    /// 256 glyph names of ZapfDingbatsEncoding; "-" is empty.
    static let dingbatsEncoding = """
        - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - space a1 a2 a202 a3 a4 a5 a119 a118 a117 a11 a12 a13 a14 a15 a16 a105 a17 a18 a19 a20 a21 a22 a23 a24 a25 a26 a27 a28 a6 a7 a8
        a9 a10 a29 a30 a31 a32 a33 a34 a35 a36 a37 a38 a39 a40 a41 a42 a43 a44 a45 a46 a47 a48 a49 a50 a51 a52 a53 a54 a55 a56 a57 a58 a59 a60 a61 a62 a63 a64 a65 a66 a67 a68 a69 a70 a71 a72 a73 a74
        a203 a75 a204 a76 a77 a78 a79 a81 a82 a83 a84 a97 a98 a99 a100 - a89 a90 a93 a94 a91 a92 a205 a85 a206 a86 a87 a88 a95 a96 - - - - - - - - - - - - - - - - - - - a101 a102 a103 a104 a106 a107
        a108 a112 a111 a110 a109 a120 a121 a122 a123 a124 a125 a126 a127 a128 a129 a130 a131 a132 a133 a134 a135 a136 a137 a138 a139 a140 a141 a142 a143 a144 a145 a146 a147 a148 a149 a150 a151 a152
        a153 a154 a155 a156 a157 a158 a159 a160 a161 a163 a164 a196 a165 a192 a166 a167 a168 a169 a170 a171 a172 a173 a162 a174 a175 a176 a177 a178 a179 a193 a180 a199 a181 a200 a182 - a201 a183 a184
        a197 a185 a194 a198 a186 a195 a187 a188 a189 a190 a191 -
        """

    /// 256 glyph names of MacExpertEncoding; "-" is empty.
    static let macExpert = """
        - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - space exclamsmall Hungarumlautsmall centoldstyle dollaroldstyle dollarsuperior ampersandsmall Acutesmall parenleftsuperior
        parenrightsuperior twodotenleader onedotenleader comma hyphen period fraction zerooldstyle oneoldstyle twooldstyle threeoldstyle fouroldstyle fiveoldstyle sixoldstyle sevenoldstyle
        eightoldstyle nineoldstyle colon semicolon - threequartersemdash - questionsmall - - - - Ethsmall - - onequarter onehalf threequarters oneeighth threeeighths fiveeighths seveneighths onethird
        twothirds - - - - - - ff fi fl ffi ffl parenleftinferior - parenrightinferior Circumflexsmall hypheninferior Gravesmall Asmall Bsmall Csmall Dsmall Esmall Fsmall Gsmall Hsmall Ismall Jsmall
        Ksmall Lsmall Msmall Nsmall Osmall Psmall Qsmall Rsmall Ssmall Tsmall Usmall Vsmall Wsmall Xsmall Ysmall Zsmall colonmonetary onefitted rupiah Tildesmall - - asuperior centsuperior - - - -
        Aacutesmall Agravesmall Acircumflexsmall Adieresissmall Atildesmall Aringsmall Ccedillasmall Eacutesmall Egravesmall Ecircumflexsmall Edieresissmall Iacutesmall Igravesmall Icircumflexsmall
        Idieresissmall Ntildesmall Oacutesmall Ogravesmall Ocircumflexsmall Odieresissmall Otildesmall Uacutesmall Ugravesmall Ucircumflexsmall Udieresissmall - eightsuperior fourinferior
        threeinferior sixinferior eightinferior seveninferior Scaronsmall - centinferior twoinferior - Dieresissmall - Caronsmall osuperior fiveinferior - commainferior periodinferior Yacutesmall -
        dollarinferior - - Thornsmall - nineinferior zeroinferior Zcaronsmall AEsmall Oslashsmall questiondownsmall oneinferior Lslashsmall - - - - - - Cedillasmall - - - - - OEsmall figuredash
        hyphensuperior - - - - exclamdownsmall - Ydieresissmall - onesuperior twosuperior threesuperior foursuperior fivesuperior sixsuperior sevensuperior ninesuperior zerosuperior - esuperior
        rsuperior tsuperior - - isuperior ssuperior dsuperior - - - - - lsuperior Ogoneksmall Brevesmall Macronsmall bsuperior nsuperior msuperior commasuperior periodsuperior Dotaccentsmall
        Ringsmall - - - -
        """

    /// The 391 standard strings of the Compact Font Format.
    static let cffStrings = """
        .notdef space exclam quotedbl numbersign dollar percent ampersand quoteright parenleft parenright asterisk plus comma hyphen period slash zero one two three four five six seven eight nine
        colon semicolon less equal greater question at A B C D E F G H I J K L M N O P Q R S T U V W X Y Z bracketleft backslash bracketright asciicircum underscore quoteleft a b c d e f g h i j k l
        m n o p q r s t u v w x y z braceleft bar braceright asciitilde exclamdown cent sterling fraction yen florin section currency quotesingle quotedblleft guillemotleft guilsinglleft
        guilsinglright fi fl endash dagger daggerdbl periodcentered paragraph bullet quotesinglbase quotedblbase quotedblright guillemotright ellipsis perthousand questiondown grave acute circumflex
        tilde macron breve dotaccent dieresis ring cedilla hungarumlaut ogonek caron emdash AE ordfeminine Lslash Oslash OE ordmasculine ae dotlessi lslash oslash oe germandbls onesuperior logicalnot
        mu trademark Eth onehalf plusminus Thorn onequarter divide brokenbar degree thorn threequarters twosuperior registered minus eth multiply threesuperior copyright Aacute Acircumflex Adieresis
        Agrave Aring Atilde Ccedilla Eacute Ecircumflex Edieresis Egrave Iacute Icircumflex Idieresis Igrave Ntilde Oacute Ocircumflex Odieresis Ograve Otilde Scaron Uacute Ucircumflex Udieresis
        Ugrave Yacute Ydieresis Zcaron aacute acircumflex adieresis agrave aring atilde ccedilla eacute ecircumflex edieresis egrave iacute icircumflex idieresis igrave ntilde oacute ocircumflex
        odieresis ograve otilde scaron uacute ucircumflex udieresis ugrave yacute ydieresis zcaron exclamsmall Hungarumlautsmall dollaroldstyle dollarsuperior ampersandsmall Acutesmall
        parenleftsuperior parenrightsuperior twodotenleader onedotenleader zerooldstyle oneoldstyle twooldstyle threeoldstyle fouroldstyle fiveoldstyle sixoldstyle sevenoldstyle eightoldstyle
        nineoldstyle commasuperior threequartersemdash periodsuperior questionsmall asuperior bsuperior centsuperior dsuperior esuperior isuperior lsuperior msuperior nsuperior osuperior rsuperior
        ssuperior tsuperior ff ffi ffl parenleftinferior parenrightinferior Circumflexsmall hyphensuperior Gravesmall Asmall Bsmall Csmall Dsmall Esmall Fsmall Gsmall Hsmall Ismall Jsmall Ksmall
        Lsmall Msmall Nsmall Osmall Psmall Qsmall Rsmall Ssmall Tsmall Usmall Vsmall Wsmall Xsmall Ysmall Zsmall colonmonetary onefitted rupiah Tildesmall exclamdownsmall centoldstyle Lslashsmall
        Scaronsmall Zcaronsmall Dieresissmall Brevesmall Caronsmall Dotaccentsmall Macronsmall figuredash hypheninferior Ogoneksmall Ringsmall Cedillasmall questiondownsmall oneeighth threeeighths
        fiveeighths seveneighths onethird twothirds zerosuperior foursuperior fivesuperior sixsuperior sevensuperior eightsuperior ninesuperior zeroinferior oneinferior twoinferior threeinferior
        fourinferior fiveinferior sixinferior seveninferior eightinferior nineinferior centinferior dollarinferior periodinferior commainferior Agravesmall Aacutesmall Acircumflexsmall Atildesmall
        Adieresissmall Aringsmall AEsmall Ccedillasmall Egravesmall Eacutesmall Ecircumflexsmall Edieresissmall Igravesmall Iacutesmall Icircumflexsmall Idieresissmall Ethsmall Ntildesmall
        Ogravesmall Oacutesmall Ocircumflexsmall Otildesmall Odieresissmall OEsmall Oslashsmall Ugravesmall Uacutesmall Ucircumflexsmall Udieresissmall Yacutesmall Thornsmall Ydieresissmall 001.000
        001.001 001.002 001.003 Black Bold Book Light Medium Regular Roman Semibold
        """

    /// Glyph widths of Helvetica.
    static let helvetica = """
        A:667 AE:1000 Aacute:667 Acircumflex:667 Adieresis:667 Agrave:667 Aring:667 Atilde:667 B:667 C:722 Ccedilla:722 D:722 E:667 Eacute:667 Ecircumflex:667 Edieresis:667 Egrave:667 Eth:722
        Euro:556 F:611 G:778 H:722 I:278 Iacute:278 Icircumflex:278 Idieresis:278 Igrave:278 J:500 K:667 L:556 Lslash:556 M:833 N:722 Ntilde:722 O:778 OE:1000 Oacute:778 Ocircumflex:778 Odieresis:778
        Ograve:778 Oslash:778 Otilde:778 P:667 Q:778 R:722 S:667 Scaron:667 T:611 Thorn:667 U:722 Uacute:722 Ucircumflex:722 Udieresis:722 Ugrave:722 V:667 W:944 X:667 Y:667 Yacute:667 Ydieresis:667
        Z:611 Zcaron:611 a:556 aacute:556 acircumflex:556 acute:333 adieresis:556 ae:889 agrave:556 ampersand:667 aring:556 asciicircum:469 asciitilde:584 asterisk:389 at:1015 atilde:556 b:556
        backslash:278 bar:260 braceleft:334 braceright:334 bracketleft:278 bracketright:278 breve:333 brokenbar:260 bullet:350 c:500 caron:333 ccedilla:500 cedilla:333 cent:556 circumflex:333
        colon:278 comma:278 copyright:737 currency:556 d:556 dagger:556 daggerdbl:556 degree:400 dieresis:333 divide:584 dollar:556 dotaccent:333 dotlessi:278 e:556 eacute:556 ecircumflex:556
        edieresis:556 egrave:556 eight:556 ellipsis:1000 emdash:1000 endash:556 equal:584 eth:556 exclam:278 exclamdown:333 f:278 fi:500 five:556 fl:500 florin:556 four:556 fraction:167 g:556
        germandbls:611 grave:333 greater:584 guillemotleft:556 guillemotright:556 guilsinglleft:333 guilsinglright:333 h:556 hungarumlaut:333 hyphen:333 i:222 iacute:278 icircumflex:278 idieresis:278
        igrave:278 j:222 k:500 l:222 less:584 logicalnot:584 lslash:222 m:833 macron:333 minus:584 mu:556 multiply:584 n:556 nine:556 ntilde:556 numbersign:556 o:556 oacute:556 ocircumflex:556
        odieresis:556 oe:944 ogonek:333 ograve:556 one:556 onehalf:834 onequarter:834 onesuperior:333 ordfeminine:370 ordmasculine:365 oslash:611 otilde:556 p:556 paragraph:537 parenleft:333
        parenright:333 percent:889 period:278 periodcentered:278 perthousand:1000 plus:584 plusminus:584 q:556 question:556 questiondown:611 quotedbl:355 quotedblbase:333 quotedblleft:333
        quotedblright:333 quoteleft:222 quoteright:222 quotesinglbase:222 quotesingle:191 r:333 registered:737 ring:333 s:500 scaron:500 section:556 semicolon:278 seven:556 six:556 slash:278
        space:278 sterling:556 t:278 thorn:556 three:556 threequarters:834 threesuperior:333 tilde:333 trademark:1000 two:556 twosuperior:333 u:556 uacute:556 ucircumflex:556 udieresis:556 ugrave:556
        underscore:556 v:500 w:722 x:500 y:500 yacute:500 ydieresis:500 yen:556 z:500 zcaron:500 zero:556
        """

    /// Glyph widths of Helvetica-Bold.
    static let helveticaBold = """
        A:722 AE:1000 Aacute:722 Acircumflex:722 Adieresis:722 Agrave:722 Aring:722 Atilde:722 B:722 C:722 Ccedilla:722 D:722 E:667 Eacute:667 Ecircumflex:667 Edieresis:667 Egrave:667 Eth:722
        Euro:556 F:611 G:778 H:722 I:278 Iacute:278 Icircumflex:278 Idieresis:278 Igrave:278 J:556 K:722 L:611 Lslash:611 M:833 N:722 Ntilde:722 O:778 OE:1000 Oacute:778 Ocircumflex:778 Odieresis:778
        Ograve:778 Oslash:778 Otilde:778 P:667 Q:778 R:722 S:667 Scaron:667 T:611 Thorn:667 U:722 Uacute:722 Ucircumflex:722 Udieresis:722 Ugrave:722 V:667 W:944 X:667 Y:667 Yacute:667 Ydieresis:667
        Z:611 Zcaron:611 a:556 aacute:556 acircumflex:556 acute:333 adieresis:556 ae:889 agrave:556 ampersand:722 aring:556 asciicircum:584 asciitilde:584 asterisk:389 at:975 atilde:556 b:611
        backslash:278 bar:280 braceleft:389 braceright:389 bracketleft:333 bracketright:333 breve:333 brokenbar:280 bullet:350 c:556 caron:333 ccedilla:556 cedilla:333 cent:556 circumflex:333
        colon:333 comma:278 copyright:737 currency:556 d:611 dagger:556 daggerdbl:556 degree:400 dieresis:333 divide:584 dollar:556 dotaccent:333 dotlessi:278 e:556 eacute:556 ecircumflex:556
        edieresis:556 egrave:556 eight:556 ellipsis:1000 emdash:1000 endash:556 equal:584 eth:611 exclam:333 exclamdown:333 f:333 fi:611 five:556 fl:611 florin:556 four:556 fraction:167 g:611
        germandbls:611 grave:333 greater:584 guillemotleft:556 guillemotright:556 guilsinglleft:333 guilsinglright:333 h:611 hungarumlaut:333 hyphen:333 i:278 iacute:278 icircumflex:278 idieresis:278
        igrave:278 j:278 k:556 l:278 less:584 logicalnot:584 lslash:278 m:889 macron:333 minus:584 mu:611 multiply:584 n:611 nine:556 ntilde:611 numbersign:556 o:611 oacute:611 ocircumflex:611
        odieresis:611 oe:944 ogonek:333 ograve:611 one:556 onehalf:834 onequarter:834 onesuperior:333 ordfeminine:370 ordmasculine:365 oslash:611 otilde:611 p:611 paragraph:556 parenleft:333
        parenright:333 percent:889 period:278 periodcentered:278 perthousand:1000 plus:584 plusminus:584 q:611 question:611 questiondown:611 quotedbl:474 quotedblbase:500 quotedblleft:500
        quotedblright:500 quoteleft:278 quoteright:278 quotesinglbase:278 quotesingle:238 r:389 registered:737 ring:333 s:556 scaron:556 section:556 semicolon:333 seven:556 six:556 slash:278
        space:278 sterling:556 t:333 thorn:611 three:556 threequarters:834 threesuperior:333 tilde:333 trademark:1000 two:556 twosuperior:333 u:611 uacute:611 ucircumflex:611 udieresis:611 ugrave:611
        underscore:556 v:556 w:778 x:556 y:556 yacute:556 ydieresis:556 yen:556 z:500 zcaron:500 zero:556
        """

    /// Glyph widths of Times-Roman.
    static let times = """
        A:722 AE:889 Aacute:722 Acircumflex:722 Adieresis:722 Agrave:722 Aring:722 Atilde:722 B:667 C:667 Ccedilla:667 D:722 E:611 Eacute:611 Ecircumflex:611 Edieresis:611 Egrave:611 Eth:722 Euro:500
        F:556 G:722 H:722 I:333 Iacute:333 Icircumflex:333 Idieresis:333 Igrave:333 J:389 K:722 L:611 Lslash:611 M:889 N:722 Ntilde:722 O:722 OE:889 Oacute:722 Ocircumflex:722 Odieresis:722
        Ograve:722 Oslash:722 Otilde:722 P:556 Q:722 R:667 S:556 Scaron:556 T:611 Thorn:556 U:722 Uacute:722 Ucircumflex:722 Udieresis:722 Ugrave:722 V:722 W:944 X:722 Y:722 Yacute:722 Ydieresis:722
        Z:611 Zcaron:611 a:444 aacute:444 acircumflex:444 acute:333 adieresis:444 ae:667 agrave:444 ampersand:778 aring:444 asciicircum:469 asciitilde:541 asterisk:500 at:921 atilde:444 b:500
        backslash:278 bar:200 braceleft:480 braceright:480 bracketleft:333 bracketright:333 breve:333 brokenbar:200 bullet:350 c:444 caron:333 ccedilla:444 cedilla:333 cent:500 circumflex:333
        colon:278 comma:250 copyright:760 currency:500 d:500 dagger:500 daggerdbl:500 degree:400 dieresis:333 divide:564 dollar:500 dotaccent:333 dotlessi:278 e:444 eacute:444 ecircumflex:444
        edieresis:444 egrave:444 eight:500 ellipsis:1000 emdash:1000 endash:500 equal:564 eth:500 exclam:333 exclamdown:333 f:333 fi:556 five:500 fl:556 florin:500 four:500 fraction:167 g:500
        germandbls:500 grave:333 greater:564 guillemotleft:500 guillemotright:500 guilsinglleft:333 guilsinglright:333 h:500 hungarumlaut:333 hyphen:333 i:278 iacute:278 icircumflex:278 idieresis:278
        igrave:278 j:278 k:500 l:278 less:564 logicalnot:564 lslash:278 m:778 macron:333 minus:564 mu:500 multiply:564 n:500 nine:500 ntilde:500 numbersign:500 o:500 oacute:500 ocircumflex:500
        odieresis:500 oe:722 ogonek:333 ograve:500 one:500 onehalf:750 onequarter:750 onesuperior:300 ordfeminine:276 ordmasculine:310 oslash:500 otilde:500 p:500 paragraph:453 parenleft:333
        parenright:333 percent:833 period:250 periodcentered:250 perthousand:1000 plus:564 plusminus:564 q:500 question:444 questiondown:444 quotedbl:408 quotedblbase:444 quotedblleft:444
        quotedblright:444 quoteleft:333 quoteright:333 quotesinglbase:333 quotesingle:180 r:333 registered:760 ring:333 s:389 scaron:389 section:500 semicolon:278 seven:500 six:500 slash:278
        space:250 sterling:500 t:278 thorn:500 three:500 threequarters:750 threesuperior:300 tilde:333 trademark:980 two:500 twosuperior:300 u:500 uacute:500 ucircumflex:500 udieresis:500 ugrave:500
        underscore:500 v:500 w:722 x:500 y:500 yacute:500 ydieresis:500 yen:500 z:444 zcaron:444 zero:500
        """

    /// Glyph widths of Times-Bold.
    static let timesBold = """
        A:722 AE:1000 Aacute:722 Acircumflex:722 Adieresis:722 Agrave:722 Aring:722 Atilde:722 B:667 C:722 Ccedilla:722 D:722 E:667 Eacute:667 Ecircumflex:667 Edieresis:667 Egrave:667 Eth:722
        Euro:500 F:611 G:778 H:778 I:389 Iacute:389 Icircumflex:389 Idieresis:389 Igrave:389 J:500 K:778 L:667 Lslash:667 M:944 N:722 Ntilde:722 O:778 OE:1000 Oacute:778 Ocircumflex:778 Odieresis:778
        Ograve:778 Oslash:778 Otilde:778 P:611 Q:778 R:722 S:556 Scaron:556 T:667 Thorn:611 U:722 Uacute:722 Ucircumflex:722 Udieresis:722 Ugrave:722 V:722 W:1000 X:722 Y:722 Yacute:722 Ydieresis:722
        Z:667 Zcaron:667 a:500 aacute:500 acircumflex:500 acute:333 adieresis:500 ae:722 agrave:500 ampersand:833 aring:500 asciicircum:581 asciitilde:520 asterisk:500 at:930 atilde:500 b:556
        backslash:278 bar:220 braceleft:394 braceright:394 bracketleft:333 bracketright:333 breve:333 brokenbar:220 bullet:350 c:444 caron:333 ccedilla:444 cedilla:333 cent:500 circumflex:333
        colon:333 comma:250 copyright:747 currency:500 d:556 dagger:500 daggerdbl:500 degree:400 dieresis:333 divide:570 dollar:500 dotaccent:333 dotlessi:278 e:444 eacute:444 ecircumflex:444
        edieresis:444 egrave:444 eight:500 ellipsis:1000 emdash:1000 endash:500 equal:570 eth:500 exclam:333 exclamdown:333 f:333 fi:556 five:500 fl:556 florin:500 four:500 fraction:167 g:500
        germandbls:556 grave:333 greater:570 guillemotleft:500 guillemotright:500 guilsinglleft:333 guilsinglright:333 h:556 hungarumlaut:333 hyphen:333 i:278 iacute:278 icircumflex:278 idieresis:278
        igrave:278 j:333 k:556 l:278 less:570 logicalnot:570 lslash:278 m:833 macron:333 minus:570 mu:556 multiply:570 n:556 nine:500 ntilde:556 numbersign:500 o:500 oacute:500 ocircumflex:500
        odieresis:500 oe:722 ogonek:333 ograve:500 one:500 onehalf:750 onequarter:750 onesuperior:300 ordfeminine:300 ordmasculine:330 oslash:500 otilde:500 p:556 paragraph:540 parenleft:333
        parenright:333 percent:1000 period:250 periodcentered:250 perthousand:1000 plus:570 plusminus:570 q:556 question:500 questiondown:500 quotedbl:555 quotedblbase:500 quotedblleft:500
        quotedblright:500 quoteleft:333 quoteright:333 quotesinglbase:333 quotesingle:278 r:444 registered:747 ring:333 s:389 scaron:389 section:500 semicolon:333 seven:500 six:500 slash:278
        space:250 sterling:500 t:333 thorn:556 three:500 threequarters:750 threesuperior:300 tilde:333 trademark:1000 two:500 twosuperior:300 u:556 uacute:556 ucircumflex:556 udieresis:556 ugrave:556
        underscore:500 v:500 w:722 x:500 y:500 yacute:500 ydieresis:500 yen:500 z:444 zcaron:444 zero:500
        """

    /// Glyph widths of Times-Italic.
    static let timesItalic = """
        A:611 AE:889 Aacute:611 Acircumflex:611 Adieresis:611 Agrave:611 Aring:611 Atilde:611 B:611 C:667 Ccedilla:667 D:722 E:611 Eacute:611 Ecircumflex:611 Edieresis:611 Egrave:611 Eth:722 Euro:500
        F:611 G:722 H:722 I:333 Iacute:333 Icircumflex:333 Idieresis:333 Igrave:333 J:444 K:667 L:556 Lslash:556 M:833 N:667 Ntilde:667 O:722 OE:944 Oacute:722 Ocircumflex:722 Odieresis:722
        Ograve:722 Oslash:722 Otilde:722 P:611 Q:722 R:611 S:500 Scaron:500 T:556 Thorn:611 U:722 Uacute:722 Ucircumflex:722 Udieresis:722 Ugrave:722 V:611 W:833 X:611 Y:556 Yacute:556 Ydieresis:556
        Z:556 Zcaron:556 a:500 aacute:500 acircumflex:500 acute:333 adieresis:500 ae:667 agrave:500 ampersand:778 aring:500 asciicircum:422 asciitilde:541 asterisk:500 at:920 atilde:500 b:500
        backslash:278 bar:275 braceleft:400 braceright:400 bracketleft:389 bracketright:389 breve:333 brokenbar:275 bullet:350 c:444 caron:333 ccedilla:444 cedilla:333 cent:500 circumflex:333
        colon:333 comma:250 copyright:760 currency:500 d:500 dagger:500 daggerdbl:500 degree:400 dieresis:333 divide:675 dollar:500 dotaccent:333 dotlessi:278 e:444 eacute:444 ecircumflex:444
        edieresis:444 egrave:444 eight:500 ellipsis:889 emdash:889 endash:500 equal:675 eth:500 exclam:333 exclamdown:389 f:278 fi:500 five:500 fl:500 florin:500 four:500 fraction:167 g:500
        germandbls:500 grave:333 greater:675 guillemotleft:500 guillemotright:500 guilsinglleft:333 guilsinglright:333 h:500 hungarumlaut:333 hyphen:333 i:278 iacute:278 icircumflex:278 idieresis:278
        igrave:278 j:278 k:444 l:278 less:675 logicalnot:675 lslash:278 m:722 macron:333 minus:675 mu:500 multiply:675 n:500 nine:500 ntilde:500 numbersign:500 o:500 oacute:500 ocircumflex:500
        odieresis:500 oe:667 ogonek:333 ograve:500 one:500 onehalf:750 onequarter:750 onesuperior:300 ordfeminine:276 ordmasculine:310 oslash:500 otilde:500 p:500 paragraph:523 parenleft:333
        parenright:333 percent:833 period:250 periodcentered:250 perthousand:1000 plus:675 plusminus:675 q:500 question:500 questiondown:500 quotedbl:420 quotedblbase:556 quotedblleft:556
        quotedblright:556 quoteleft:333 quoteright:333 quotesinglbase:333 quotesingle:214 r:389 registered:760 ring:333 s:389 scaron:389 section:500 semicolon:333 seven:500 six:500 slash:278
        space:250 sterling:500 t:278 thorn:500 three:500 threequarters:750 threesuperior:300 tilde:333 trademark:980 two:500 twosuperior:300 u:500 uacute:500 ucircumflex:500 udieresis:500 ugrave:500
        underscore:500 v:444 w:667 x:444 y:444 yacute:444 ydieresis:444 yen:500 z:389 zcaron:389 zero:500
        """

    /// Glyph widths of Times-BoldItalic.
    static let timesBoldItalic = """
        A:667 AE:944 Aacute:667 Acircumflex:667 Adieresis:667 Agrave:667 Aring:667 Atilde:667 B:667 C:667 Ccedilla:667 D:722 E:667 Eacute:667 Ecircumflex:667 Edieresis:667 Egrave:667 Eth:722 Euro:500
        F:667 G:722 H:778 I:389 Iacute:389 Icircumflex:389 Idieresis:389 Igrave:389 J:500 K:667 L:611 Lslash:611 M:889 N:722 Ntilde:722 O:722 OE:944 Oacute:722 Ocircumflex:722 Odieresis:722
        Ograve:722 Oslash:722 Otilde:722 P:611 Q:722 R:667 S:556 Scaron:556 T:611 Thorn:611 U:722 Uacute:722 Ucircumflex:722 Udieresis:722 Ugrave:722 V:667 W:889 X:667 Y:611 Yacute:611 Ydieresis:611
        Z:611 Zcaron:611 a:500 aacute:500 acircumflex:500 acute:333 adieresis:500 ae:722 agrave:500 ampersand:778 aring:500 asciicircum:570 asciitilde:570 asterisk:500 at:832 atilde:500 b:500
        backslash:278 bar:220 braceleft:348 braceright:348 bracketleft:333 bracketright:333 breve:333 brokenbar:220 bullet:350 c:444 caron:333 ccedilla:444 cedilla:333 cent:500 circumflex:333
        colon:333 comma:250 copyright:747 currency:500 d:500 dagger:500 daggerdbl:500 degree:400 dieresis:333 divide:570 dollar:500 dotaccent:333 dotlessi:278 e:444 eacute:444 ecircumflex:444
        edieresis:444 egrave:444 eight:500 ellipsis:1000 emdash:1000 endash:500 equal:570 eth:500 exclam:389 exclamdown:389 f:333 fi:556 five:500 fl:556 florin:500 four:500 fraction:167 g:500
        germandbls:500 grave:333 greater:570 guillemotleft:500 guillemotright:500 guilsinglleft:333 guilsinglright:333 h:556 hungarumlaut:333 hyphen:333 i:278 iacute:278 icircumflex:278 idieresis:278
        igrave:278 j:278 k:500 l:278 less:570 logicalnot:606 lslash:278 m:778 macron:333 minus:606 mu:576 multiply:570 n:556 nine:500 ntilde:556 numbersign:500 o:500 oacute:500 ocircumflex:500
        odieresis:500 oe:722 ogonek:333 ograve:500 one:500 onehalf:750 onequarter:750 onesuperior:300 ordfeminine:266 ordmasculine:300 oslash:500 otilde:500 p:500 paragraph:500 parenleft:333
        parenright:333 percent:833 period:250 periodcentered:250 perthousand:1000 plus:570 plusminus:570 q:500 question:500 questiondown:500 quotedbl:555 quotedblbase:500 quotedblleft:500
        quotedblright:500 quoteleft:333 quoteright:333 quotesinglbase:333 quotesingle:278 r:389 registered:747 ring:333 s:389 scaron:389 section:500 semicolon:333 seven:500 six:500 slash:278
        space:250 sterling:500 t:278 thorn:500 three:500 threequarters:750 threesuperior:300 tilde:333 trademark:1000 two:500 twosuperior:300 u:556 uacute:556 ucircumflex:556 udieresis:556 ugrave:556
        underscore:500 v:444 w:667 x:500 y:444 yacute:444 ydieresis:444 yen:500 z:389 zcaron:389 zero:500
        """

    /// Glyph widths of Symbol.
    static let symbolWidths = """
        Alpha:722 Beta:667 Chi:722 Delta:612 Epsilon:611 Eta:722 Euro:750 Gamma:603 Ifraktur:686 Iota:333 Kappa:722 Lambda:686 Mu:889 Nu:722 Omega:768 Omicron:722 Phi:763 Pi:768 Psi:795 Rfraktur:795
        Rho:556 Sigma:592 Tau:611 Theta:741 Upsilon:690 Upsilon1:620 Xi:645 Zeta:611 aleph:823 alpha:631 ampersand:778 angle:768 angleleft:329 angleright:329 apple:790 approxequal:549 arrowboth:1042
        arrowdblboth:1042 arrowdbldown:603 arrowdblleft:987 arrowdblright:987 arrowdblup:603 arrowdown:603 arrowhorizex:1000 arrowleft:987 arrowright:987 arrowup:603 arrowvertex:603 asteriskmath:500
        bar:200 beta:549 braceex:494 braceleft:480 braceleftbt:494 braceleftmid:494 bracelefttp:494 braceright:480 bracerightbt:494 bracerightmid:494 bracerighttp:494 bracketleft:333
        bracketleftbt:384 bracketleftex:384 bracketlefttp:384 bracketright:333 bracketrightbt:384 bracketrightex:384 bracketrighttp:384 bullet:460 carriagereturn:658 chi:549 circlemultiply:768
        circleplus:768 club:753 colon:278 comma:250 congruent:549 copyrightsans:790 copyrightserif:790 degree:400 delta:494 diamond:753 divide:549 dotmath:250 eight:500 element:713 ellipsis:1000
        emptyset:823 epsilon:439 equal:549 equivalence:549 eta:603 exclam:333 existential:549 five:500 florin:500 four:500 fraction:167 gamma:411 gradient:713 greater:549 greaterequal:549 heart:753
        infinity:713 integral:274 integralbt:686 integralex:686 integraltp:686 intersection:768 iota:329 kappa:549 lambda:549 less:549 lessequal:549 logicaland:603 logicalnot:713 logicalor:603
        lozenge:494 minus:549 minute:247 mu:576 multiply:549 nine:500 notelement:713 notequal:549 notsubset:713 nu:521 numbersign:500 omega:686 omega1:713 omicron:549 one:500 parenleft:333
        parenleftbt:384 parenleftex:384 parenlefttp:384 parenright:333 parenrightbt:384 parenrightex:384 parenrighttp:384 partialdiff:494 percent:833 period:250 perpendicular:658 phi:521 phi1:603
        pi:549 plus:549 plusminus:549 product:823 propersubset:713 propersuperset:713 proportional:713 psi:686 question:444 radical:549 radicalex:500 reflexsubset:713 reflexsuperset:713
        registersans:790 registerserif:790 rho:549 second:411 semicolon:278 seven:500 sigma:603 sigma1:439 similar:549 six:500 slash:278 space:250 spade:753 suchthat:439 summation:713 tau:439
        therefore:863 theta:521 theta1:631 three:500 trademarksans:786 trademarkserif:890 two:500 underscore:500 union:768 universal:713 upsilon:576 weierstrass:987 xi:493 zero:500 zeta:494
        """

    /// Glyph widths of ZapfDingbats.
    static let dingbatsWidths = """
        a1:974 a10:692 a100:668 a101:732 a102:544 a103:544 a104:910 a105:911 a106:667 a107:760 a108:760 a109:626 a11:960 a110:694 a111:595 a112:776 a117:690 a118:791 a119:790 a12:939 a120:788
        a121:788 a122:788 a123:788 a124:788 a125:788 a126:788 a127:788 a128:788 a129:788 a13:549 a130:788 a131:788 a132:788 a133:788 a134:788 a135:788 a136:788 a137:788 a138:788 a139:788 a14:855
        a140:788 a141:788 a142:788 a143:788 a144:788 a145:788 a146:788 a147:788 a148:788 a149:788 a15:911 a150:788 a151:788 a152:788 a153:788 a154:788 a155:788 a156:788 a157:788 a158:788 a159:788
        a16:933 a160:894 a161:838 a162:924 a163:1016 a164:458 a165:924 a166:918 a167:927 a168:928 a169:928 a17:945 a170:834 a171:873 a172:828 a173:924 a174:917 a175:930 a176:931 a177:463 a178:883
        a179:836 a18:974 a180:867 a181:696 a182:874 a183:760 a184:946 a185:865 a186:967 a187:831 a188:873 a189:927 a19:755 a190:970 a191:918 a192:748 a193:836 a194:771 a195:888 a196:748 a197:771
        a198:888 a199:867 a2:961 a20:846 a200:696 a201:874 a202:974 a203:762 a204:759 a205:509 a206:410 a21:762 a22:761 a23:571 a24:677 a25:763 a26:760 a27:759 a28:754 a29:786 a3:980 a30:788 a31:788
        a32:790 a33:793 a34:794 a35:816 a36:823 a37:789 a38:841 a39:823 a4:719 a40:833 a41:816 a42:831 a43:923 a44:744 a45:723 a46:749 a47:790 a48:792 a49:695 a5:789 a50:776 a51:768 a52:792 a53:759
        a54:707 a55:708 a56:682 a57:701 a58:826 a59:815 a6:494 a60:789 a61:789 a62:707 a63:687 a64:696 a65:689 a66:786 a67:787 a68:713 a69:791 a7:552 a70:785 a71:791 a72:873 a73:761 a74:762 a75:759
        a76:892 a77:892 a78:788 a79:784 a8:537 a81:438 a82:138 a83:277 a84:415 a85:509 a86:410 a87:234 a88:234 a89:390 a9:577 a90:390 a91:276 a92:276 a93:317 a94:317 a95:334 a96:334 a97:392 a98:392
        a99:668 space:278
        """

}
