import Foundation
import Testing
@testable import DuckDevelopCore

@Suite("Batch Export Naming & XMP Sidecar Writer")
struct BatchExportAndXMPTests {
    // MARK: - BatchExportNaming

    @Test("BatchExportNaming leaves unique names untouched")
    func uniqueNamesPreserved() {
        let names = BatchExportNaming.uniqueFileNames(
            baseNames: ["DSC0001", "DSC0002", "DSC0003"],
            fileExtension: "jpg"
        )
        #expect(names == ["DSC0001.jpg", "DSC0002.jpg", "DSC0003.jpg"])
    }

    @Test("BatchExportNaming deduplicates repeated base names with -2, -3 suffixes")
    func duplicatesGetSuffixes() {
        let names = BatchExportNaming.uniqueFileNames(
            baseNames: ["IMG_001", "IMG_002", "IMG_001", "IMG_001", "IMG_002"],
            fileExtension: "heic"
        )
        #expect(names == ["IMG_001.heic", "IMG_002.heic", "IMG_001-2.heic", "IMG_001-3.heic", "IMG_002-2.heic"])
    }

    @Test("BatchExportNaming avoids case-insensitive and pre-existing suffix collisions")
    func caseInsensitiveAndExistingSuffixCollision() {
        let names = BatchExportNaming.uniqueFileNames(
            baseNames: ["Photo", "Photo-2", "photo", "PHOTO"],
            fileExtension: "tiff"
        )
        #expect(names == ["Photo.tiff", "Photo-2.tiff", "photo-3.tiff", "PHOTO-4.tiff"])
    }

    // MARK: - XMPSidecarWriter

    @Test("XMPSidecarWriter replaces element-form xmp:Rating and digiKam:PickLabel without leaving stale tags")
    func elementFormUpdatedCleanly() {
        let existing = """
        <x:xmpmeta xmlns:x="adobe:ns:meta/">
         <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description rdf:about=""
            xmlns:xmp="http://ns.adobe.com/xap/1.0/"
            xmlns:digiKam="http://www.digikam.org/ns/1.0/">
           <xmp:Rating>3</xmp:Rating>
           <digiKam:PickLabel>1</digiKam:PickLabel>
           <xmp:Label>Rejected</xmp:Label>
          </rdf:Description>
         </rdf:RDF>
        </x:xmpmeta>
        """
        let updated = XMPSidecarWriter.updatedXML(
            existingXML: existing,
            rating: 5,
            pickLabel: 3,
            label: "Picked"
        )
        #expect(!updated.contains("<xmp:Rating>"))
        #expect(!updated.contains("<digiKam:PickLabel>"))
        #expect(!updated.contains("<xmp:Label>"))
        #expect(FastXMPMetadataParser.parse(xml: updated) == FastParsedXMP(rating: 5, flagCode: 1))

        // Clearing the flag should remove xmp:Label completely
        let cleared = XMPSidecarWriter.updatedXML(
            existingXML: existing,
            rating: 0,
            pickLabel: 0,
            label: ""
        )
        #expect(!cleared.contains("xmp:Label"))
        #expect(FastXMPMetadataParser.parse(xml: cleared) == FastParsedXMP(rating: 0, flagCode: 0))
    }

    @Test("XMPSidecarWriter replaces single-quoted attributes without duplicating them")
    func singleQuotedAttributesUpdated() {
        let existing = """
        <x:xmpmeta xmlns:x='adobe:ns:meta/'>
         <rdf:RDF xmlns:rdf='http://www.w3.org/1999/02/22-rdf-syntax-ns#'>
          <rdf:Description rdf:about=''
            xmlns:xmp='http://ns.adobe.com/xap/1.0/'
            xmlns:digiKam='http://www.digikam.org/ns/1.0/'
            xmp:Rating='2'
            digiKam:PickLabel='3'
            xmp:Label='Picked'/>
         </rdf:RDF>
        </x:xmpmeta>
        """
        let updated = XMPSidecarWriter.updatedXML(
            existingXML: existing,
            rating: 4,
            pickLabel: 1,
            label: "Rejected"
        )
        #expect(!updated.contains("xmp:Rating='2'"))
        #expect(!updated.contains("digiKam:PickLabel='3'"))
        #expect(!updated.contains("xmp:Label='Picked'"))
        #expect(FastXMPMetadataParser.parse(xml: updated) == FastParsedXMP(rating: 4, flagCode: -1))
    }
}
