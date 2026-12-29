// TODO: error if line needs wrapping
// TODO: error if document is bigger than 1 page -> cv must be short
// TODO: error if md contains unexpected nodes

const std = @import("std");
const cmark = @import("cmark");
const haru = @import("haru");

const usage =
    \\Usage: resumark MARKDOWN_FILE PDF_FILE
    \\Version: 0.1
    \\
;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();

    const all_args = try init.minimal.args.toSlice(arena);
    const args = all_args[1..];

    if (args.len != 2) {
        std.debug.print("{s}", .{usage});
        return;
    }

    const markdown_file = args[0];
    const pdf_file = args[1];

    const MB = 1024 * 1024;
    const markdown = try std.Io.Dir.cwd().readFileAlloc(init.io, markdown_file, arena, .limited(1 * MB));

    try markdown_to_pdf(markdown, pdf_file);
}

fn markdown_to_pdf(markdown: []const u8, pdf_file: [*c]const u8) !void {
    const doc = haru.HPDF_New(libharu_error_handler, null);
    if (doc == null) {
        return error.CannotCreatePDFObject;
    }

    const page = haru.HPDF_AddPage(doc);

    const max_x: f32 = haru.HPDF_Page_GetWidth(page);
    const max_y: f32 = haru.HPDF_Page_GetHeight(page);

    const font_size_text = 9;
    const font_size_head = 14;
    const indent = 15;
    const line_height = 16;

    const font = haru.HPDF_GetFont(doc, "Helvetica", null);
    if (haru.HPDF_GetError(doc) != haru.HPDF_OK) return error.FailedToGetFont;

    const font_bold = haru.HPDF_GetFont(doc, "Helvetica-Bold", null);
    if (haru.HPDF_GetError(doc) != haru.HPDF_OK) return error.FailedToGetBoldFont;

    const font_italic = haru.HPDF_GetFont(doc, "Helvetica-Oblique", null);
    if (haru.HPDF_GetError(doc) != haru.HPDF_OK) return error.FailedToGetBoldFont;

    const font_bold_italic = haru.HPDF_GetFont(doc, "Helvetica-BoldOblique", null);
    if (haru.HPDF_GetError(doc) != haru.HPDF_OK) return error.FailedToGetBoldItalicFont;

    // counters, not bools, because these can nest (e.g. STRONG inside HEADING)
    var bold: u32 = 0;
    var italic: u32 = 0;
    var font_size: f32 = font_size_text;

    const list_item_prefix = "- ";
    var list_item_prefix_width: f32 = 0;

    var left: f32 = indent; // where the current line starts
    var x: f32 = left; // where the next text goes
    var y: f32 = max_y - 20;

    const root = cmark.cmark_parse_document(
        markdown.ptr,
        markdown.len,
        cmark.CMARK_OPT_DEFAULT,
    );

    const iter = cmark.cmark_iter_new(root);
    while (true) {
        const event = cmark.cmark_iter_next(iter);
        if (event == cmark.CMARK_EVENT_DONE) {
            break;
        }
        const node = cmark.cmark_iter_get_node(iter);
        const node_type = cmark.cmark_node_get_type(node);
        const node_type_string = cmark.cmark_node_get_type_string(node);

        switch (event) {
            cmark.CMARK_EVENT_ENTER => {
                // std.debug.print("info: -> {s}\n", .{node_type_string});

                switch (node_type) {
                    cmark.CMARK_NODE_DOCUMENT, cmark.CMARK_NODE_PARAGRAPH => {
                        // ignore
                    },

                    cmark.CMARK_NODE_SOFTBREAK, cmark.CMARK_NODE_LINEBREAK => {
                        x = left;
                        y -= line_height;
                    },

                    cmark.CMARK_NODE_STRONG => {
                        bold += 1;
                    },

                    cmark.CMARK_NODE_EMPH => {
                        italic += 1;
                    },

                    cmark.CMARK_NODE_HEADING => {
                        const level = cmark.cmark_node_get_heading_level(node);
                        font_size = @floatFromInt(font_size_head - (level * 2));
                        bold += 1;
                    },

                    cmark.CMARK_NODE_LIST => {
                        left += indent;
                        x = left;
                    },

                    cmark.CMARK_NODE_ITEM => {
                        if (haru.HPDF_Page_SetFontAndSize(page, font, font_size_text) != haru.HPDF_OK) return error.FailedToSetFontForITEM;
                        list_item_prefix_width = haru.HPDF_Page_TextWidth(page, list_item_prefix);
                        if (haru.HPDF_Page_BeginText(page) != haru.HPDF_OK) return error.FailedToBeginITEM;
                        if (haru.HPDF_Page_TextOut(page, x, y, list_item_prefix) != haru.HPDF_OK) return error.FailedToPrintITEM;
                        if (haru.HPDF_Page_EndText(page) != haru.HPDF_OK) return error.FailedToEndITEM;
                        left += list_item_prefix_width;
                        x = left;
                    },

                    cmark.CMARK_NODE_TEXT => {
                        const text = cmark.cmark_node_get_literal(node);
                        const text_font = if (bold > 0 and italic > 0) font_bold_italic else if (bold > 0) font_bold else if (italic > 0) font_italic else font;
                        if (haru.HPDF_Page_SetFontAndSize(page, text_font, font_size) != haru.HPDF_OK) return error.FailedToSetFontForTEXT;
                        if (haru.HPDF_Page_BeginText(page) != haru.HPDF_OK) return error.FailedToBeginTEXT;
                        if (haru.HPDF_Page_TextOut(page, x, y, text) != haru.HPDF_OK) return error.FailedToPrintTEXT;
                        if (haru.HPDF_Page_EndText(page) != haru.HPDF_OK) return error.FailedToEndTEXT;
                        x += haru.HPDF_Page_TextWidth(page, text);
                    },

                    cmark.CMARK_NODE_LINK => {
                        std.debug.print("error: node not supported: '{s}'\n", .{node_type_string});
                        return error.UnsupportedNode;
                    },

                    else => {
                        std.debug.print("warning: node entered but not handled: '{s}'\n", .{node_type_string});
                    },
                }
            },

            cmark.CMARK_EVENT_EXIT => {
                // std.debug.print("info: <- {s}\n", .{node_type_string});

                switch (node_type) {
                    cmark.CMARK_NODE_STRONG => {
                        bold -= 1;
                    },

                    cmark.CMARK_NODE_EMPH => {
                        italic -= 1;
                    },

                    cmark.CMARK_NODE_LIST => {
                        left -= indent;
                        x = left;
                    },

                    cmark.CMARK_NODE_ITEM => {
                        left -= list_item_prefix_width;
                        x = left;
                    },

                    cmark.CMARK_NODE_HEADING => {
                        bold -= 1;
                        font_size = font_size_text;
                        x = left;
                        y -= line_height;
                    },

                    cmark.CMARK_NODE_PARAGRAPH => {
                        x = left;
                        y -= line_height;
                    },

                    else => {
                        // ignore
                    },
                }
            },

            else => unreachable,
        }
    }

    if (haru.HPDF_SaveToFile(doc, pdf_file) != haru.HPDF_OK) return error.FailedToSaveFile;

    _ = max_x; // TODO: use this for line wrap
}

fn libharu_error_handler(
    error_no: haru.HPDF_STATUS,
    detail_no: haru.HPDF_STATUS,
    user_data: ?*anyopaque,
) callconv(.c) void {
    _ = user_data;
    std.debug.print("error: libharu error_no 0x{x:0>4}, detail_no 0x{x:0>4}\n", .{ error_no, detail_no });
}
