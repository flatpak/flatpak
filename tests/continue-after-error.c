#include "config.h"

#include <flatpak.h>

typedef struct
{
  const char *failing_ref;
  const char *extension;
  FlatpakError extension_error;
  gboolean failed;
  gboolean saw_extension_error;
} ExpectedErrors;

static gboolean
on_operation_error (FlatpakTransaction            *transaction,
                    FlatpakTransactionOperation   *op,
                    const GError                  *error,
                    FlatpakTransactionErrorDetails details,
                    gpointer                       user_data)
{
  ExpectedErrors *expected = user_data;
  const char *ref = flatpak_transaction_operation_get_ref (op);

  if (g_str_equal (ref, expected->extension))
    {
      g_assert_error (error, FLATPAK_ERROR, expected->extension_error);
      expected->saw_extension_error = TRUE;
    }
  else
    {
      g_assert_cmpstr (ref, ==, expected->failing_ref);
      g_assert_false (g_error_matches (error, FLATPAK_ERROR, FLATPAK_ERROR_SKIPPED));
      expected->failed = TRUE;
    }

  return TRUE;
}

int
main (int argc, char **argv)
{
  g_autoptr(GError) error = NULL;
  g_autoptr(FlatpakInstallation) installation = NULL;
  g_autoptr(FlatpakTransaction) transaction = NULL;
  ExpectedErrors expected = { 0 };

  g_assert_cmpint (argc, ==, 5);
  expected.failing_ref = argv[3];
  expected.extension = argv[4];
  installation = flatpak_installation_new_user (NULL, &error);
  g_assert_no_error (error);
  transaction = flatpak_transaction_new_for_installation (installation, NULL, &error);
  g_assert_no_error (error);
  flatpak_transaction_add_uninstall (transaction, argv[1], &error);
  g_assert_no_error (error);
  if (g_str_equal (argv[2], "update"))
    {
      expected.extension_error = FLATPAK_ERROR_RUNTIME_USED;
      flatpak_transaction_add_update (transaction, expected.failing_ref, NULL, NULL, &error);
    }
  else
    {
      g_assert_cmpstr (argv[2], ==, "uninstall");
      expected.extension_error = FLATPAK_ERROR_SKIPPED;
      flatpak_transaction_add_uninstall (transaction, expected.failing_ref, &error);
    }
  g_assert_no_error (error);
  g_signal_connect (transaction, "operation-error", G_CALLBACK (on_operation_error), &expected);
  flatpak_transaction_run (transaction, NULL, &error);
  g_assert_no_error (error);
  g_assert_true (expected.failed);
  g_assert_true (expected.saw_extension_error);
  return 0;
}
