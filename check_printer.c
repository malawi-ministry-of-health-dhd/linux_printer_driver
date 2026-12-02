#include <cups/cups.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>

static const char *const printer_model = "LabelPrinter OCBP-T4201, TSPL2, 203 dpi";
static const char *const formats[] = {
    "application/vnd.ocom-epl",
    "application/vnd.ocom-zpl"
};

static int supports_format(ipp_attribute_t *attribute, const char *format)
{
    for (int index = 0; attribute && index < ippGetCount(attribute); ++index) {
        const char *value = ippGetString(attribute, index, NULL);
        if (value && strcmp(value, format) == 0)
            return 1;
    }
    return 0;
}

static int check_printer(ipp_t *response, const char *queue)
{
    const char *model = ippGetString(
        ippFindAttribute(response, "printer-make-and-model", IPP_TAG_TEXT), 0, NULL);
    if (!model || strcmp(model, printer_model) != 0) {
        fprintf(stderr, "ERROR: CUPS queue '%s' uses '%s'. Expected '%s'.\n",
                queue, model ? model : "unknown driver", printer_model);
        return 1;
    }

    ipp_attribute_t *supported =
        ippFindAttribute(response, "document-format-supported", IPP_TAG_MIMETYPE);
    for (size_t index = 0; index < sizeof(formats) / sizeof(formats[0]); ++index) {
        if (!supports_format(supported, formats[index])) {
            fprintf(stderr, "ERROR: CUPS queue '%s' does not accept %s.\n",
                    queue, formats[index]);
            return 1;
        }
    }
    return 0;
}

int main(int argc, char **argv)
{
    if (argc != 2 || !argv[1][0] || strpbrk(argv[1], "/# \t\r\n")) {
        fprintf(stderr, "Usage: %s QUEUE\n", argv[0]);
        return 1;
    }
    const char *queue = argv[1];

    char printer_uri[HTTP_MAX_URI];
    if (httpAssembleURIf(HTTP_URI_CODING_ALL, printer_uri, sizeof(printer_uri),
                        "ipp", NULL, "localhost", 0, "/printers/%s", queue)
            != HTTP_URI_STATUS_OK) {
        fprintf(stderr, "ERROR: cannot build a CUPS URI for queue '%s'.\n", queue);
        return 1;
    }
    const char *resource = printer_uri + strlen("ipp://localhost");
    const char *server = cupsServer();
    http_t *connection = httpConnect2(server, ippPort(), NULL, AF_UNSPEC,
                                     cupsEncryption(), 1, 5000, NULL);
    if (!connection) {
        fprintf(stderr, "ERROR: cannot connect to CUPS server '%s'.\n", server);
        return 1;
    }
    httpSetTimeout(connection, 5.0, NULL, NULL);

    static const char *const attributes[] = {
        "printer-make-and-model",
        "document-format-supported"
    };
    ipp_t *request = ippNewRequest(IPP_OP_GET_PRINTER_ATTRIBUTES);
    ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_URI, "printer-uri",
                 NULL, printer_uri);
    ippAddStrings(request, IPP_TAG_OPERATION, IPP_TAG_KEYWORD, "requested-attributes",
                  sizeof(attributes) / sizeof(attributes[0]), NULL, attributes);

    ipp_t *response = cupsDoRequest(connection, request, resource);
    int result = 1;
    if (!response || ippGetStatusCode(response) >= IPP_STATUS_ERROR_BAD_REQUEST) {
        fprintf(stderr, "ERROR: cannot query CUPS queue '%s' on '%s': %s\n",
                queue, server, cupsLastErrorString());
    } else {
        result = check_printer(response, queue);
    }
    ippDelete(response);
    httpClose(connection);

    if (result != 0) {
        fprintf(stderr,
                "On the CUPS server, install the OCOM driver, restart CUPS if needed,\n"
                "and run sudo ocom-t4201-setup --queue NAME --no-test for this queue.\n");
        return result;
    }
    printf("CUPS queue '%s' is ready for OCOM EPL and ZPL.\n", queue);
    return 0;
}
