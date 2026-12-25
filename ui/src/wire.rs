//! Wire types for the Pasto socket. Field names and optionality match `core/protocol.blood`.

use rune_json::Value;

/// A value that can be a field of a wire object.
pub trait Field: Sized {
    fn read(value: Option<&Value>) -> Option<Self>;
    /// `None` leaves the key out of the object.
    fn write(&self) -> Option<Value>;
}

impl Field for bool {
    fn read(value: Option<&Value>) -> Option<Self> {
        value?.as_bool()
    }
    fn write(&self) -> Option<Value> {
        Some((*self).into())
    }
}

impl Field for i64 {
    fn read(value: Option<&Value>) -> Option<Self> {
        value?.as_i64()
    }
    fn write(&self) -> Option<Value> {
        Some((*self).into())
    }
}

impl Field for String {
    fn read(value: Option<&Value>) -> Option<Self> {
        value?.as_str().map(str::to_owned)
    }
    fn write(&self) -> Option<Value> {
        Some(self.into())
    }
}

impl<T: Field> Field for Option<T> {
    fn read(value: Option<&Value>) -> Option<Self> {
        match value {
            None | Some(Value::Null) => Some(None),
            some => T::read(some).map(Some),
        }
    }
    fn write(&self) -> Option<Value> {
        self.as_ref()?.write()
    }
}

impl<T: Field> Field for Vec<T> {
    fn read(value: Option<&Value>) -> Option<Self> {
        value?.as_array()?.iter().map(|item| T::read(Some(item))).collect()
    }
    fn write(&self) -> Option<Value> {
        Some(Value::Array(self.iter().filter_map(Field::write).collect()))
    }
}

macro_rules! wire {
    ($($(#[$meta:meta])* struct $name:ident { $($field:ident: $ty:ty = $key:literal,)* })*) => {$(
        $(#[$meta])*
        #[derive(Clone, Debug, Default, PartialEq)]
        pub struct $name { $(pub $field: $ty,)* }

        impl $name {
            pub fn from_json(value: &Value) -> Result<Self, String> {
                if value.as_object().is_none() {
                    return Err(concat!(stringify!($name), " is not an object").into());
                }
                Ok(Self { $($field: <$ty as Field>::read(value.get($key)).ok_or(
                    concat!(stringify!($name), ".", $key, " is missing or malformed"),
                )?,)* })
            }

            pub fn to_json(&self) -> Value {
                let mut entries = Vec::new();
                $(if let Some(value) = self.$field.write() {
                    entries.push(($key.to_owned(), value));
                })*
                Value::Object(entries)
            }

            /// Takes every field `other` has set.
            #[allow(dead_code)]
            pub fn merge(&mut self, other: Self) {
                $(if other.$field.write().is_some() {
                    self.$field = other.$field;
                })*
            }
        }

        impl Field for $name {
            fn read(value: Option<&Value>) -> Option<Self> { Self::from_json(value?).ok() }
            fn write(&self) -> Option<Value> { Some(self.to_json()) }
        }
    )*};
}

wire! {
    /// Every key is optional: `settingsSet` sends only what changed.
    struct Settings {
        launch_at_login: Option<bool> = "launchAtLogin",
        check_for_updates_automatically: Option<bool> = "checkForUpdatesAutomatically",
        paste_automatically: Option<bool> = "pasteAutomatically",
        plain_text_mode: Option<bool> = "plainTextMode",
        is_paused: Option<bool> = "isPaused",
        has_completed_onboarding: Option<bool> = "hasCompletedOnboarding",
        use_transparent_background: Option<bool> = "useTransparentBackground",
        compact_mode: Option<bool> = "compactMode",
        drawer_height: Option<i64> = "drawerHeight",
        show_during_screen_sharing: Option<bool> = "showDuringScreenSharing",
        sound_effects_enabled: Option<bool> = "soundEffectsEnabled",
        cycle_pinboards_on_repeat_shortcut: Option<bool> = "cyclePinboardsOnRepeatShortcut",
        menu_bar_click_opens_popover_list: Option<bool> = "menuBarClickOpensPopoverList",
        plain_text_paste_shortcut_enabled: Option<bool> = "plainTextPasteShortcutEnabled",
        mcp_http_server_enabled: Option<bool> = "mcpHTTPServerEnabled",
        mcp_http_port: Option<i64> = "mcpHTTPPort",
        mcp_http_allow_remote: Option<bool> = "mcpHTTPAllowRemote",
        capture_text: Option<bool> = "captureText",
        capture_images: Option<bool> = "captureImages",
        capture_files: Option<bool> = "captureFiles",
        history_limit: Option<i64> = "historyLimit",
        sort_order: Option<String> = "sortOrder",
        auto_delete_interval: Option<String> = "autoDeleteInterval",
        ignored_apps: Option<Vec<String>> = "ignoredApps",
        ignore_remote_clipboard: Option<bool> = "ignoreRemoteClipboard",
        ignore_password_managers: Option<bool> = "ignorePasswordManagers",
        link_previews_enabled: Option<bool> = "linkPreviewsEnabled",
        shortcuts: Option<Vec<String>> = "shortcuts",
    }

    struct WireColor {
        hex: String = "hex",
        rgb: String = "rgb",
        hsl: String = "hsl",
    }

    struct Pinboard {
        index: i64 = "index",
        id: String = "id",
        short_id: String = "shortID",
        name: String = "name",
        color_hex: String = "colorHex",
        sort_order: i64 = "sortOrder",
        item_count: i64 = "itemCount",
    }

    struct Item {
        index: i64 = "index",
        id: String = "id",
        short_id: String = "shortID",
        kind: String = "kind",
        content_type: String = "contentType",
        created_at: String = "createdAt",
        custom_title: Option<String> = "customTitle",
        preview: String = "preview",
        text_content: Option<String> = "textContent",
        character_count: i64 = "characterCount",
        total_size_bytes: i64 = "totalSizeBytes",
        is_pinned: bool = "isPinned",
        // Pinboard names, not IDs.
        pinboards: Vec<String> = "pinboards",
        source_app_name: Option<String> = "sourceAppName",
        source_app_bundle_id: Option<String> = "sourceAppBundleID",
        detected_url: Option<String> = "detectedURL",
        link_title: Option<String> = "linkTitle",
        color: Option<WireColor> = "color",
        image_width: Option<i64> = "imageWidth",
        image_height: Option<i64> = "imageHeight",
        ocr_text: Option<String> = "ocrText",
        file_paths: Option<Vec<String>> = "filePaths",
        formats: Option<Vec<String>> = "formats",
        source_app_color_hex: Option<String> = "sourceAppColorHex",
    }

    struct Status {
        backend_mode: String = "backendMode",
        app_running: bool = "appRunning",
        is_paused: bool = "isPaused",
        plain_text_mode: bool = "plainTextMode",
        compact_mode: bool = "compactMode",
        accessibility_trusted: bool = "accessibilityTrusted",
        item_count: i64 = "itemCount",
        pinned_count: i64 = "pinnedCount",
        pinboard_count: i64 = "pinboardCount",
        stack_active: bool = "stackActive",
        stack_count: i64 = "stackCount",
        store_path: String = "storePath",
        socket_path: String = "socketPath",
        mcp_http_endpoint: Option<String> = "mcpHTTPEndpoint",
    }

    struct Stack {
        is_active: bool = "isActive",
        items: Vec<Item> = "items",
    }

    struct Request {
        command: String = "command",
        query: Option<String> = "query",
        targets: Option<Vec<String>> = "targets",
        text: Option<String> = "text",
        title: Option<String> = "title",
        clear_title: Option<bool> = "clearTitle",
        pinboard: Option<String> = "pinboard",
        create_pinboard_if_missing: Option<bool> = "createPinboardIfMissing",
        color: Option<String> = "color",
        file_paths: Option<Vec<String>> = "filePaths",
        image_path: Option<String> = "imagePath",
        kind_filter: Option<String> = "kindFilter",
        app_filter: Option<String> = "appFilter",
        since_filter: Option<String> = "sinceFilter",
        pinned_only: Option<bool> = "pinnedOnly",
        limit: Option<i64> = "limit",
        plain_text: Option<bool> = "plainText",
        no_clipboard: Option<bool> = "noClipboard",
        include_pinned: Option<bool> = "includePinned",
        target_app: Option<String> = "targetApp",
        include_raw_data: Option<bool> = "includeRawData",
        paste_on_pop: Option<bool> = "pasteOnPop",
        uti: Option<String> = "uti",
        separator: Option<String> = "separator",
        settings: Option<Settings> = "settings",
        position: Option<i64> = "position",
    }

    struct Response {
        ok: bool = "ok",
        message: Option<String> = "message",
        error: Option<String> = "error",
        status: Option<Status> = "status",
        item: Option<Item> = "item",
        items: Option<Vec<Item>> = "items",
        pinboard: Option<Pinboard> = "pinboard",
        pinboards: Option<Vec<Pinboard>> = "pinboards",
        stack: Option<Stack> = "stack",
        raw_image_base64: Option<String> = "rawImageBase64",
        raw_data_base64: Option<String> = "rawDataBase64",
        raw_data_uti: Option<String> = "rawDataUTI",
        settings: Option<Settings> = "settings",
    }
}

impl Request {
    pub fn new(command: &str) -> Self {
        Self { command: command.into(), ..Self::default() }
    }

    /// A command that acts on one history item.
    pub fn on(command: &str, id: &str) -> Self {
        Self { targets: Some(vec![id.into()]), ..Self::new(command) }
    }

    /// A command that acts on one Pinboard.
    pub fn board(command: &str, id: &str) -> Self {
        Self { pinboard: Some(id.into()), ..Self::new(command) }
    }

    pub fn change(settings: Settings) -> Self {
        Self { settings: Some(settings), ..Self::new("settingsSet") }
    }
}

/// What changed in the daemon. Events carry no payload: re-read what you need.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Event {
    Items,
    Pinboards,
    Stack,
    Settings,
    OpenDrawer,
    CloseDrawer,
}

impl Event {
    /// `None` for an event added by a newer daemon.
    pub fn from_name(name: &str) -> Option<Self> {
        Some(match name {
            "itemsChanged" => Self::Items,
            "pinboardsChanged" => Self::Pinboards,
            "stackChanged" => Self::Stack,
            "settingsChanged" => Self::Settings,
            "openDrawer" => Self::OpenDrawer,
            "closeDrawer" => Self::CloseDrawer,
            _ => return None,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn requests_omit_absent_fields_and_use_wire_names() {
        let mut request = Request::on("paste", "abc");
        request.plain_text = Some(true);
        assert_eq!(
            rune_json::to_string(&request.to_json()).unwrap(),
            r#"{"command":"paste","targets":["abc"],"plainText":true}"#
        );
    }

    #[test]
    fn settings_changes_hold_only_changed_keys() {
        let request = Request::change(Settings {
            mcp_http_port: Some(2048),
            ignored_apps: Some(vec![]),
            ..Settings::default()
        });
        assert_eq!(
            rune_json::to_string(&request.to_json()).unwrap(),
            r#"{"command":"settingsSet","settings":{"mcpHTTPPort":2048,"ignoredApps":[]}}"#
        );
    }

    #[test]
    fn a_minimal_item_reads_and_round_trips() {
        let json = r#"{"index":1,"id":"a","shortID":"a","kind":"text","contentType":"text",
            "createdAt":"2026-07-01T10:00:00Z","preview":"hi","characterCount":2,
            "totalSizeBytes":2,"isPinned":false,"pinboards":["Work"],"newerKey":[1]}"#;
        let item = Item::from_json(&rune_json::parse_owned(json).unwrap()).unwrap();
        assert_eq!(item.pinboards, ["Work"]);
        assert_eq!(item.text_content, None);
        assert_eq!(Item::from_json(&item.to_json()).unwrap(), item);
    }

    #[test]
    fn a_missing_required_field_is_named() {
        let json = rune_json::parse_owned(r#"{"isActive":true}"#).unwrap();
        let error = Stack::from_json(&json).unwrap_err();
        assert_eq!(error, "Stack.items is missing or malformed");
    }
}
