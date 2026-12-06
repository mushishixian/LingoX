/// The dedicated "LingoX" note type created in Anki by the settings button.
/// Fields hold LingoX card columns; the templates render a readable card with
/// a typing box when a typing answer exists.
const kLingoxModelName = 'LingoX';

const kLingoxModelFields = [
  'Front',
  'Back',
  'TypeAnswer',
  'Original',
  'Suggestion',
  'Source',
];

/// Anki field name -> LingoX column key (see `kAnkiColumns`).
const Map<String, String> kLingoxFieldMap = {
  'Front': 'front',
  'Back': 'back',
  'TypeAnswer': 'typingAnswer',
  'Original': 'originalText',
  'Suggestion': 'suggestionText',
  'Source': 'source',
};

const kLingoxTemplateName = 'Card 1';

const kLingoxFrontTemplate =
    '<div class="lx-front">{{Front}}</div>'
    '{{#TypeAnswer}}<div class="lx-type">{{type:TypeAnswer}}</div>{{/TypeAnswer}}';

const kLingoxBackTemplate =
    '<div class="lx-front">{{Front}}</div>'
    '<hr id=answer>'
    '{{#TypeAnswer}}<div class="lx-type">{{type:TypeAnswer}}</div>{{/TypeAnswer}}'
    '<div class="lx-back">{{Back}}</div>'
    '{{#Original}}<div class="lx-orig">原句：{{Original}}</div>{{/Original}}'
    '{{#Suggestion}}<div class="lx-sugg">建议：{{Suggestion}}</div>{{/Suggestion}}'
    '{{#Source}}<div class="lx-source">{{Source}}</div>{{/Source}}';

const kLingoxCss = '''
.card { font-family: -apple-system, "Segoe UI", "PingFang SC", "Microsoft YaHei", sans-serif; font-size: 20px; line-height: 1.6; color: #1f2328; background: #fff; text-align: left; max-width: 680px; margin: 0 auto; padding: 16px; }
.nightMode.card, .night_mode .card { color: #e6e6e6; background: #1e1e1e; }
.lx-front { font-size: 22px; font-weight: 600; text-align: center; }
.lx-type { margin: 16px 0; text-align: center; }
#typeans { font-size: 20px; width: 100%; box-sizing: border-box; }
.lx-back ul, .lx-back ol { padding-left: 1.4em; }
.lx-back blockquote { border-left: 3px solid #6366f1; padding-left: 12px; color: #57606a; margin-left: 0; }
.lx-back code { background: rgba(127,127,127,.15); padding: 1px 4px; border-radius: 4px; }
.lx-back pre { background: rgba(127,127,127,.15); padding: 8px; overflow-x: auto; }
.lx-orig { color: #cf222e; text-decoration: line-through; margin-top: 12px; }
.lx-sugg { color: #1a7f37; font-weight: 600; }
.lx-source { margin-top: 16px; font-size: 13px; color: #8c959f; }
''';
