/* taglib.vapi — the part of TagLib's C library (taglib, tag_c.h) that Music uses:
 * reading a song's tags and the picture it carries (music/tags.vala), and, for the
 * checks, writing tags. TagLib has no Vala binding of its own. */
[CCode (cheader_filename = "taglib/tag_c.h", lower_case_cprefix = "taglib_")]
namespace TagLib {
    public void set_strings_unicode (bool unicode);
    public void set_string_management_enabled (bool management);
    public void free (void* pointer);
    public void* file_new (string filename);
    public void file_free (void* file);
    public bool file_is_valid (void* file);
    public void* file_tag (void* file);
    public void* file_audioproperties (void* file);
    public bool file_save (void* file);
    public char* tag_title (void* tag);
    public char* tag_artist (void* tag);
    public char* tag_album (void* tag);
    public uint tag_track (void* tag);
    public int audioproperties_length (void* properties);
    public char** property_get (void* file, string prop);
    public void property_free (char** props);
    public void property_set (void* file, string prop, string? value);
    public void* complex_property_get (void* file, string key);
    public void complex_property_free (void* props);

    [CCode (cname = "TagLib_Complex_Property_Picture_Data", has_type_id = false, destroy_function = "")]
    public struct PictureData {
        public char* mimeType;
        public char* description;
        public char* pictureType;
        public char* data;
        public uint size;
    }

    public void picture_from_complex_property (void* props, ref PictureData picture);

    // writing a picture (the checks): an attribute, its value of a type of TagLib_Variant_Type
    [CCode (cname = "TagLib_Variant", has_type_id = false, destroy_function = "")]
    public struct Variant {
        public int type;          // 7: a string, 9: bytes
        public uint size;         // the bytes' size
        [CCode (cname = "value.stringValue")]
        public char* text;        // value.stringValue / value.byteVectorValue share the place
    }

    [CCode (cname = "TagLib_Complex_Property_Attribute", has_type_id = false, destroy_function = "")]
    public struct Attribute {
        public char* key;
        public Variant value;
    }

    public bool complex_property_set (void* file, string key, void** attributes);
    public bool complex_property_set_append (void* file, string key, void** attributes);
}
