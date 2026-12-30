import ToolModel

/// Every tool runner in the app, in catalog order. A test checks that all 100 tools have exactly one.
enum RunnerList {
    static let all: [any ToolRunner.Type] = organize + layout + export + create + scan + edit + protect + optimize

    private static let organize: [any ToolRunner.Type] = [MergeRunner.self, InterleaveRunner.self, SplitRunner.self, PageOrderRunner.self, InsertPagesRunner.self, RemoveBlankRunner.self, CompareRunner.self]
    private static let layout: [any ToolRunner.Type] = [CropRunner.self, TrimRunner.self, ResizeRunner.self, MarginsRunner.self, SheetRunner.self, RecolorRunner.self, PageTextRunner.self]
    private static let export: [any ToolRunner.Type] = [TextExportRunner.self, TableExportRunner.self, SlideExportRunner.self, ComicExportRunner.self, ImageExportRunner.self, LongImageRunner.self, ExtractImagesRunner.self, ArchiveRunner.self]
    private static let create: [any ToolRunner.Type] = [ImagesToPDF.self, DrawingsToPDF.self, DocumentsToPDF.self, ComicToPDF.self, MailToPDF.self, CameraToPDF.self]
    private static let scan: [any ToolRunner.Type] = [OCRRunner.self, ScanPagesRunner.self, ScanSplitRunner.self, AutoRenameRunner.self]
    private static let edit: [any ToolRunner.Type] = [EditContentRunner.self, PlaceMarksRunner.self, FillFormRunner.self, DetectFieldsRunner.self, FlattenRunner.self, WatermarkRunner.self, AnnotateRunner.self, RemoveAnnotationsRunner.self, BookmarksRunner.self]
    private static let protect: [any ToolRunner.Type] = [RedactRunner.self, AutoRedactRunner.self, PasswordRunner.self, PrivacyRunner.self, CertificateRunner.self]
    private static let optimize: [any ToolRunner.Type] = [CompressRunner.self, RepairRunner.self, InspectRunner.self]
}
