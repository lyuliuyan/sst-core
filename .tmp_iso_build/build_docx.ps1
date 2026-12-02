param(
  [Parameter(Mandatory = $true)][string]$ContentFile,
  [Parameter(Mandatory = $true)][string]$OutputDocx
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

function Esc([string]$s) {
  if ($null -eq $s) { return '' }
  $s = $s.Replace('&', '&amp;').Replace('<', '&lt;').Replace('>', '&gt;').Replace('"', '&quot;')
  return $s
}

function Para([string]$style, [string]$text, [string]$extraPPr, [string]$extraRPr) {
  $p = '<w:p><w:pPr><w:pStyle w:val="' + $style + '"/>' + $extraPPr + '</w:pPr>'
  if ($text -ne '') {
    $p += '<w:r><w:rPr>' + $extraRPr + '</w:rPr><w:t xml:space="preserve">' + (Esc $text) + '</w:t></w:r>'
  }
  $p += '</w:p>'
  return $p
}

$lines = Get-Content -LiteralPath $ContentFile -Encoding UTF8
$sb = New-Object System.Text.StringBuilder

foreach ($raw in $lines) {
  $line = $raw
  if ($null -eq $line) { continue }
  if ($line.Trim() -eq '') { continue }

  $idx = $line.IndexOf(' ')
  if ($idx -lt 0) { $tag = $line; $txt = '' } else { $tag = $line.Substring(0, $idx); $txt = $line.Substring($idx + 1).Trim() }

  switch ($tag) {
    '#TITLE'  { [void]$sb.Append((Para 'Title' $txt '' '')) }
    '#SUB'    { [void]$sb.Append((Para 'Subtitle' $txt '' '')) }
    '#META'   { [void]$sb.Append((Para 'Meta' $txt '' '')) }
    '#H1'     { [void]$sb.Append((Para 'Heading1' $txt '' '')) }
    '#H2'     { [void]$sb.Append((Para 'Heading2' $txt '' '')) }
    '#H3'     { [void]$sb.Append((Para 'Heading3' $txt '' '')) }
    '#H4'     { [void]$sb.Append((Para 'Heading4' $txt '' '')) }
    '#P'      { [void]$sb.Append((Para 'Body' $txt '' '')) }
    '#B'      { [void]$sb.Append((Para 'Bullet' ('- ' + $txt) '' '')) }
    '#B2'     { [void]$sb.Append((Para 'Bullet2' ('- ' + $txt) '' '')) }
    '#Q'      { [void]$sb.Append((Para 'Note' $txt '' '')) }
    '#FG'     { [void]$sb.Append((Para 'FigureBox' $txt '' '')) }
    '#FC'     { [void]$sb.Append((Para 'FigureCaption' $txt '' '')) }
    '#TC'     { [void]$sb.Append((Para 'TocLine' $txt '' '')) }
    '#IDX'    { [void]$sb.Append((Para 'IndexLine' $txt '' '')) }
    '#PB'     { [void]$sb.Append('<w:p><w:r><w:br w:type="page"/></w:r></w:p>') }
    '#DASH'   { [void]$sb.Append((Para 'Body' '----------------------------------------------------------------' '' '')) }
    default   { Write-Error ('未知标记: ' + $line) }
  }
}

$bodyXml = $sb.ToString()

$sectPr = @'
<w:sectPr>
<w:headerReference w:type="default" r:id="rIdHdr"/>
<w:footerReference w:type="default" r:id="rIdFtr"/>
<w:pgSz w:w="11906" w:h="16838"/>
<w:pgMar w:top="1701" w:right="1417" w:bottom="1701" w:left="1701" w:header="850" w:footer="850" w:gutter="0"/>
<w:cols w:space="708"/>
<w:docGrid w:linePitch="312"/>
</w:sectPr>
'@
$sectPr = ($sectPr -replace "`r?`n", '')

$documentXml = @'
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><w:body>PLACEHOLDER_BODYPLACEHOLDER</w:body></w:document>
'@
$documentXml = $documentXml.Replace('PLACEHOLDER_BODYPLACEHOLDER', $bodyXml).Replace("`r`n", '')
$documentXml = $documentXml.Replace('</w:body>', $sectPr + '</w:body>')

$stylesXml = @'
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
<w:docDefaults>
<w:rPrDefault><w:rPr><w:rFonts w:ascii="Times New Roman" w:hAnsi="Times New Roman" w:eastAsia="宋体" w:cs="Times New Roman"/><w:sz w:val="21"/><w:szCs w:val="21"/><w:lang w:val="en-US" w:eastAsia="zh-CN"/></w:rPr></w:rPrDefault>
<w:pPrDefault><w:pPr><w:spacing w:before="0" w:after="120" w:line="300" w:lineRule="auto"/></w:pPr></w:pPrDefault>
</w:docDefaults>
<w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/></w:style>
<w:style w:type="paragraph" w:styleId="Body"><w:name w:val="Body Text"/><w:basedOn w:val="Normal"/><w:pPr><w:spacing w:after="120" w:line="312" w:lineRule="auto"/><w:ind w:firstLine="420"/><w:jc w:val="both"/></w:pPr><w:rPr><w:sz w:val="21"/></w:rPr></w:style>
<w:style w:type="paragraph" w:styleId="Title"><w:name w:val="Title"/><w:basedOn w:val="Normal"/><w:pPr><w:spacing w:before="240" w:after="180"/><w:jc w:val="center"/><w:ind w:firstLine="0"/></w:pPr><w:rPr><w:rFonts w:eastAsia="黑体"/><w:b/><w:sz w:val="34"/><w:szCs w:val="34"/></w:rPr></w:style>
<w:style w:type="paragraph" w:styleId="Subtitle"><w:name w:val="Subtitle"/><w:basedOn w:val="Normal"/><w:pPr><w:spacing w:after="120"/><w:jc w:val="center"/><w:ind w:firstLine="0"/></w:pPr><w:rPr><w:rFonts w:eastAsia="黑体"/><w:sz w:val="26"/><w:szCs w:val="26"/></w:rPr></w:style>
<w:style w:type="paragraph" w:styleId="Meta"><w:name w:val="Meta"/><w:basedOn w:val="Normal"/><w:pPr><w:spacing w:after="60"/><w:jc w:val="center"/><w:ind w:firstLine="0"/></w:pPr><w:rPr><w:sz w:val="19"/><w:szCs w:val="19"/></w:rPr></w:style>
<w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/><w:basedOn w:val="Normal"/><w:pPr><w:keepNext/><w:keepLines/><w:spacing w:before="360" w:after="160"/><w:outlineLvl w:val="0"/><w:ind w:firstLine="0"/></w:pPr><w:rPr><w:rFonts w:eastAsia="黑体"/><w:b/><w:sz w:val="28"/><w:szCs w:val="28"/></w:rPr></w:style>
<w:style w:type="paragraph" w:styleId="Heading2"><w:name w:val="heading 2"/><w:basedOn w:val="Normal"/><w:pPr><w:keepNext/><w:keepLines/><w:spacing w:before="280" w:after="120"/><w:outlineLvl w:val="1"/><w:ind w:firstLine="0"/></w:pPr><w:rPr><w:rFonts w:eastAsia="黑体"/><w:b/><w:sz w:val="24"/><w:szCs w:val="24"/></w:rPr></w:style>
<w:style w:type="paragraph" w:styleId="Heading3"><w:name w:val="heading 3"/><w:basedOn w:val="Normal"/><w:pPr><w:keepNext/><w:keepLines/><w:spacing w:before="220" w:after="100"/><w:outlineLvl w:val="2"/><w:ind w:firstLine="0"/></w:pPr><w:rPr><w:rFonts w:eastAsia="黑体"/><w:b/><w:sz w:val="22"/><w:szCs w:val="22"/></w:rPr></w:style>
<w:style w:type="paragraph" w:styleId="Heading4"><w:name w:val="heading 4"/><w:basedOn w:val="Normal"/><w:pPr><w:keepNext/><w:keepLines/><w:spacing w:before="180" w:after="80"/><w:outlineLvl w:val="3"/><w:ind w:firstLine="0"/></w:pPr><w:rPr><w:b/><w:sz w:val="21"/><w:szCs w:val="21"/></w:rPr></w:style>
<w:style w:type="paragraph" w:styleId="Bullet"><w:name w:val="List Bullet"/><w:basedOn w:val="Normal"/><w:pPr><w:spacing w:after="60" w:line="300" w:lineRule="auto"/><w:ind w:left="850" w:hanging="360"/><w:jc w:val="both"/></w:pPr></w:style>
<w:style w:type="paragraph" w:styleId="Bullet2"><w:name w:val="List Bullet 2"/><w:basedOn w:val="Normal"/><w:pPr><w:spacing w:after="60" w:line="300" w:lineRule="auto"/><w:ind w:left="1280" w:hanging="360"/><w:jc w:val="both"/></w:pPr></w:style>
<w:style w:type="paragraph" w:styleId="Note"><w:name w:val="Note Text"/><w:basedOn w:val="Normal"/><w:pPr><w:spacing w:after="120" w:line="288" w:lineRule="auto"/><w:ind w:left="567" w:right="284" w:firstLine="0"/><w:jc w:val="both"/></w:pPr><w:rPr><w:sz w:val="20"/><w:szCs w:val="20"/></w:rPr></w:style>
<w:style w:type="paragraph" w:styleId="FigureBox"><w:name w:val="Figure Box"/><w:basedOn w:val="Normal"/><w:pPr><w:spacing w:before="120" w:after="60"/><w:ind w:left="420" w:right="420" w:firstLine="0"/><w:jc w:val="center"/><w:pBdr><w:top w:val="single" w:sz="6" w:space="6" w:color="999999"/><w:left w:val="single" w:sz="6" w:space="8" w:color="999999"/><w:bottom w:val="single" w:sz="6" w:space="6" w:color="999999"/><w:right w:val="single" w:sz="6" w:space="8" w:color="999999"/></w:pBdr><w:shd w:val="clear" w:color="auto" w:fill="F5F5F5"/></w:pPr></w:style>
<w:style w:type="paragraph" w:styleId="FigureCaption"><w:name w:val="Figure Caption"/><w:basedOn w:val="Normal"/><w:pPr><w:keepLines/><w:spacing w:before="60" w:after="240"/><w:ind w:firstLine="0"/><w:jc w:val="center"/></w:pPr><w:rPr><w:b/><w:sz w:val="20"/><w:szCs w:val="20"/></w:rPr></w:style>
<w:style w:type="paragraph" w:styleId="TocLine"><w:name w:val="TOC Line"/><w:basedOn w:val="Normal"/><w:pPr><w:spacing w:after="40" w:line="288" w:lineRule="auto"/><w:ind w:left="420" w:hanging="420" w:firstLine="0"/><w:jc w:val="both"/></w:pPr><w:rPr><w:sz w:val="20"/><w:szCs w:val="20"/></w:rPr></w:style>
<w:style w:type="paragraph" w:styleId="IndexLine"><w:name w:val="Index Line"/><w:basedOn w:val="Normal"/><w:pPr><w:spacing w:after="20" w:line="264" w:lineRule="auto"/><w:ind w:left="567" w:hanging="567" w:firstLine="0"/><w:jc w:val="both"/></w:pPr><w:rPr><w:sz w:val="20"/><w:szCs w:val="20"/></w:rPr></w:style>
</w:styles>
'@
$stylesXml = $stylesXml -replace "`r?`n", ''

$headerXml = @'
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:hdr xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><w:p><w:pPr><w:pStyle w:val="Meta"/><w:tabs><w:tab w:val="right" w:pos="8504"/></w:tabs><w:ind w:firstLine="0"/></w:pPr><w:r><w:tab/></w:r><w:r><w:t xml:space="preserve">ISO 15926-1:2004(E)</w:t></w:r></w:p></w:hdr>
'@
$headerXml = $headerXml -replace "`r?`n", ''

$footerXml = @'
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:ftr xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><w:p><w:pPr><w:pStyle w:val="Meta"/><w:tabs><w:tab w:val="right" w:pos="8504"/></w:tabs><w:ind w:firstLine="0"/><w:pBdr><w:top w:val="single" w:sz="4" w:space="2" w:color="AAAAAA"/></w:pBdr></w:pPr><w:r><w:t xml:space="preserve">© ISO 2004 – 保留所有权利</w:t></w:r><w:r><w:tab/></w:r><w:r><w:t xml:space="preserve">第 </w:t></w:r><w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText xml:space="preserve"> PAGE </w:instrText></w:r><w:r><w:fldChar w:fldCharType="separate"/></w:r><w:r><w:t>1</w:t></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r><w:r><w:t xml:space="preserve"> 页</w:t></w:r></w:p></w:ftr>
'@
$footerXml = $footerXml -replace "`r?`n", ''

$contentTypes = @'
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/><Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/><Override PartName="/word/settings.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.settings+xml"/><Override PartName="/word/header1.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.header+xml"/><Override PartName="/word/footer1.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.footer+xml"/><Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/><Override PartName="/docProps/app.xml" ContentType="application/vnd.openxmlformats-officedocument.extended-properties+xml"/></Types>
'@
$contentTypes = $contentTypes -replace "`r?`n", ''

$rootRels = @'
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/><Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties" Target="docProps/app.xml"/></Relationships>
'@
$rootRels = $rootRels -replace "`r?`n", ''

$docRels = @'
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rIdSty" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/><Relationship Id="rIdSet" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/settings" Target="settings.xml"/><Relationship Id="rIdHdr" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/header" Target="header1.xml"/><Relationship Id="rIdFtr" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/footer" Target="footer1.xml"/></Relationships>
'@
$docRels = $docRels -replace "`r?`n", ''

$settingsXml = @'
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:settings xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:zoom w:percent="100"/><w:defaultTabStop w:val="708"/><w:characterSpacingControl w:val="compressPunctuation"/></w:settings>
'@
$settingsXml = $settingsXml -replace "`r?`n", ''

$coreXml = @'
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"><dc:title>ISO 15926-1:2004 工业自动化系统与集成 寿命周期数据集成 第1部分：总则与基本原则（中文译本）</dc:title><dc:subject>ISO 15926-1:2004 中文翻译</dc:subject><dc:creator>中文译本</dc:creator><cp:category>国际标准 / 过程工厂寿命周期数据</cp:category></cp:coreProperties>
'@
$coreXml = $coreXml -replace "`r?`n", ''

$appXml = @'
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/extended-properties" xmlns:vt="http://schemas.openxmlformats.org/officeDocument/2006/docPropsVTypes"><Application>Qoder docx builder</Application></Properties>
'@
$appXml = $appXml -replace "`r?`n", ''

$outFull = (Resolve-Path -LiteralPath (Split-Path -Parent $OutputDocx)).Path
$outName = Split-Path -Leaf $OutputDocx
$target = Join-Path $outFull $outName
if (Test-Path -LiteralPath $target) { Remove-Item -LiteralPath $target -Force }

$utf8 = New-Object System.Text.UTF8Encoding($false)
$fs = [System.IO.File]::Open($target, [System.IO.FileMode]::CreateNew)
$zip = New-Object System.IO.Compression.ZipArchive($fs, [System.IO.Compression.ZipArchiveMode]::Create)

function Add-Part($zipArchive, [string]$name, [string]$content, [System.Text.UTF8Encoding]$enc) {
  $entry = $zipArchive.CreateEntry($name, [System.IO.Compression.CompressionLevel]::Optimal)
  $s = $entry.Open()
  $bytes = $enc.GetBytes($content)
  $s.Write($bytes, 0, $bytes.Length)
  $s.Dispose()
}

Add-Part $zip '[Content_Types].xml' $contentTypes $utf8
Add-Part $zip '_rels/.rels' $rootRels $utf8
Add-Part $zip 'word/document.xml' $documentXml $utf8
Add-Part $zip 'word/styles.xml' $stylesXml $utf8
Add-Part $zip 'word/settings.xml' $settingsXml $utf8
Add-Part $zip 'word/header1.xml' $headerXml $utf8
Add-Part $zip 'word/footer1.xml' $footerXml $utf8
Add-Part $zip 'word/_rels/document.xml.rels' $docRels $utf8
Add-Part $zip 'docProps/core.xml' $coreXml $utf8
Add-Part $zip 'docProps/app.xml' $appXml $utf8

$zip.Dispose()
$fs.Dispose()

Write-Output ('OK -> ' + $target)
Write-Output ('size: ' + (Get-Item -LiteralPath $target).Length + ' bytes')
