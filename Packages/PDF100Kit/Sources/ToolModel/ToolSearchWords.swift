/// The words of the search, beside the names and keywords of the catalog.
extension ToolSearch {
    static let pdf: Set<String> = ["pdf", "pdfs", "пдф", "पीडीएफ"]
    /// Words that come before what a person has: "a PDF from photos".
    static let from: Set<String> = ["from", "de", "desde", "depuis", "da", "aus", "von", "van", "из", "من"]
    /// Words that say nothing about the tool.
    static let stop: Set<String> = Set(split("""
        a the my to pdf пдф पीडीएफ file files into and of in from make how i do does can you please want need for with on it this that is me which what app tool
        el la los las un una uno al del de en para por con y e o os as um uma do da dos das no na em com le les une des du et au avec sur il lo gli di della dal dei per come como
        der die das ein eine einen zu als mit und von aus den dem wie het een van naar met hoe do z na i w jak bir ve ke dan dari yang desde depuis
        archivo archivos arquivo arquivos ficheiro fichier fichiers datei dateien bestand bestanden plik dosya berkas fil filer
        в из на и с файл файлы как को में से का की के एक करें करे करना कैसे फाइल फ़ाइल את של ל מ ב קובץ קבצים איך إلى الى من في ملف ملفات كيف を に の から へ 把 文件 파일
        """))
    /// Words that fit many tools, so they only help to rank.
    static let soft: Set<String> = Set(split("""
        convert converter conversion change create put get document documents online free best
        convertir convertidor converter conversor transformar pasar cambiar convertire trasformare konvertieren umwandeln omzetten konwertuj zamien donustur cevir ubah
        documento documentos dokument dokumente doc документ конвертировать преобразовать बदलें बदलना कन्वर्ट दस्तावेज़ המרה להמיר המרת המר מסמך تحويل تحويله مستند 変換 转换 转 轉換 轉 転 变换 변환 문서
        página páginas seite seiten pagine pagina strona strony sayfa halaman страница страницы страниц पेज पृष्ठ עמוד עמודים דף דפים صفحة صفحات ページ 页面 페이지
        """)).union(adding)
    static let adding: Set<String> = Set(split("add put insert agregar añadir adicionar inserir insertar ajouter insérer aggiungere inserire hinzufügen einfügen toevoegen dodaj ekle tambah добавить вставить जोड़ें להוסיף הוסף اضافة 追加 添加 插入 추가"))
    /// What people call a tool elsewhere, and in the other big languages. Only for the tools most people look for.
    static let more: [String: String] = [
        "merge": "unite unir juntar combinar fusionar mesclar fusionner assembler combiner unire zusammenfügen zusammenführen verbinden samenvoegen połącz łączenie scal birleştir gabung gabungkan sammanfoga объединить соединить जोड़ें जोड़ना मिलाएं मर्ज מיזוג למזג לאחד איחוד חיבור دمج جمع 結合 合并 合併 합치기 병합",
        "split-ranges": "dividir separar cortar diviser séparer découper dividere dividi separare teilen trennen aufteilen splitsen podziel dziel böl ayır pisah pisahkan bagi dela разделить разбить विभाजित अलग बांटें פיצול לפצל לחלק تقسيم فصل 分割 拆分 분할 나누기",
        "extract": "extraer extrair extraire estrarre extrahieren uitpakken wyodrębnij çıkar ekstrak извлечь निकालें חילוץ לחלץ استخراج 抽出 提取 추출",
        "delete-pages": "eliminar borrar quitar excluir apagar remover supprimer enlever eliminare rimuovere löschen entfernen verwijderen usuń sil hapus удалить हटाएं מחיקה למחוק הסרת حذف ازالة 削除 删除 刪除 삭제",
        "remove-blank": "delete erase",
        "reorder": "ordenar reordenar organizar réorganiser riordinare sortieren anordnen sorteren sıralama urutkan упорядочить क्रम לסדר סידור ترتيب 並べ替え 排序 순서",
        "rotate": "girar rotar rodar pivoter tourner ruotare drehen draaien obróć döndür putar rotera повернуть घुमाएं סיבוב לסובב تدوير 回転 旋转 旋轉 회전",
        "crop": "recortar cortar rogner recadrer ritagliare zuschneiden bijsnijden przytnij kırp potong beskär обрезать काटें क्रॉप חיתוך לחתוך قص トリミング 裁剪 자르기",
        "resize": "resize rescale tamaño tamanho taille dimensione größe grootte rozmiar boyut ukuran размер आकार גודל حجم サイズ 大小 크기",
        "n-up": "nup imposition multiple",
        "grayscale": "greyscale colour grises cinza noir gris grigi schwarzweiß grau grijs czarno siyah hitam серый काला שחור رمادي 白黒 黑白 흑백",
        "adjust-colors": "colour colours",
        "deskew": "deskew",
        "to-archive": "archival accessibility",
        "page-numbers": "numerar numeración numeração páginas numéroter numéro numeri seitenzahlen seitennummern paginanummers numery sayfa numarası nomor halaman нумерация номера पृष्ठ संख्या מספור מספרי ترقيم ページ番号 页码 頁碼 쪽번호",
        "to-word": "convert converter editable ворд वर्ड וורד وورد ワード 워드", "from-word": "convert converter ворд वर्ड וורד وورد ワード 워드",
        "to-powerpoint": "ppt convert पावरपॉइंट פאוורפוינט بوربوينت パワーポイント 파워포인트", "from-powerpoint": "पावरपॉइंट פאוורפוינט بوربوينت パワーポイント 파워포인트",
        "to-csv": "xlsx xls sheet эксель एक्सेल אקסל اكسل エクセル 엑셀", "from-excel": "sheet эксель एक्सेल אקסל اكسل エクセル 엑셀",
        "to-jpg": "convert imagen imágenes imagem imagens immagine bild bilder afbeelding obraz resim gambar изображение картинка фото фотографии foto fotos תמונה תמונות صورة صور छवि फोटो 画像 写真 图片 圖片 이미지 사진",
        "from-jpg": "convert imagen imágenes imagem imagens immagine bild bilder afbeelding obraz resim gambar изображение картинка фото фотографии foto fotos תמונה תמונות صورة صور छवि फोटो 画像 写真 图片 圖片 이미지 사진",
        "from-png": "imagen imágenes imagem imagens foto fotos", "from-heic": "foto fotos imagen imagem",
        "to-html": "webpage", "from-html": "webpage página pagina site strona страница сайт वेबपेज אתר موقع 网页 網頁",
        "to-text": "extract texto texte testo tekst metin teks текст पाठ טקסט نص テキスト 文本 텍스트",
        "from-text": "texto texte testo tekst metin teks текст पाठ טקסט نص テキスト 文本 텍스트",
        "from-camera": "scanner scanning escanear escáner digitalizar scannerizzare scansionare scansione numériser scannen einscannen skanuj skaner tara tarama tarayıcı pindai сканировать скан сканер स्कैन סריקה לסרוק סורק مسح ماسح スキャン 扫描 掃描 스캔",
        "ocr": "texterkennung reconocimiento reconhecimento reconnaissance riconoscimento распознать распознавание searchable",
        "edit-content": "editor whiteout erase editar modificar modifier modifica modificare bearbeiten bewerken edytuj düzenle edit redigera редактировать изменить संपादित एडिट עריכה לערוך تعديل تحرير 編集 编辑 編輯 편집",
        "add-content": "whiteout textbox",
        "sign": "esign signing signer firmar firma assinar assinatura signature firmare unterschreiben unterschrift signieren ondertekenen handtekening podpisz podpis imzala imza tanda tangan tandatangan signera underskrift подписать подпись हस्ताक्षर साइन חתימה לחתום חתום توقيع 署名 サイン 签名 簽名 서명",
        "fill-form": "fillable rellenar formulario preencher formulário remplir formulaire compilare modulo ausfüllen formular invullen formulier wypełnij formularz doldur isi formulir заполнить форма анкета फॉर्म भरें טופס למלא מילוי ملء نموذج フォーム 記入 表单 填写 양식",
        "watermark-text": "watermarking marca agua filigrane filigrana wasserzeichen watermerk znak wodny filigran vattenstämpel водяной знак वॉटरमार्क סימן מים علامة مائية 透かし 水印 워터마크",
        "annotate": "annotate annotation annotations markup mark comments drawing marker resaltar subrayar anotar destacar surligner annoter evidenziare markieren kommentieren markeren zaznacz vurgula sorot выделить комментарий हाइलाइट סימון להדגיש تمييز ハイライト 注释 高亮 주석",
        "redact": "blackout blur tachar censurar ocultar tarjar caviarder masquer oscurare schwärzen zwartmaken karart скрыть закрасить השחרה להסתיר اخفاء 墨消し 涂黑",
        "encrypt": "lock contraseña proteger bloquear senha protéger verrouiller passe proteggere passwort kennwort schützen sperren wachtwoord beveiligen hasło zabezpiecz şifre parola kilitle sandi kunci lösenord пароль защитить पासवर्ड लॉक סיסמה סיסמא לנעול הגנה كلمة المرور حماية قفل パスワード 保護 密码 加密 密碼 비밀번호 암호",
        "unlock": "crack desbloquear déverrouiller sbloccare entsperren ontgrendelen odblokuj buka снять разблокировать अनलॉक לפתוח פתיחה فتح 解除 解锁 解鎖 해제",
        "compress": "optimize optimise optimizer compressor lighter minify comprimir reducir reduzir diminuir compresser réduire comprimere ridurre komprimieren verkleinern comprimeren verkleinen kompresuj zmniejsz sıkıştır küçült kompres perkecil komprimera сжать уменьшить сжатие कंप्रेस छोटा संपीड़ित דחיסה לדחוס כיווץ להקטין ضغط تصغير 圧縮 压缩 壓縮 압축",
        "repair": "recover reparar réparer riparare reparieren repareren napraw onar perbaiki восстановить исправить ठीक תיקון לתקן اصلاح 修復 修复 복구",
    ]
}
