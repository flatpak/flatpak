#include "config.h"

#include <flatpak.h>

typedef struct
{
  FlatpakInstallation *installation;
  const char *remote;
  const char *consumer;
  const char *extension;
  const char *group_parent;
  gboolean installed_consumer;
  unsigned int starts;
  unsigned int errors;
} Fixture;

static void
on_new_operation (FlatpakTransaction          *transaction,
                  FlatpakTransactionOperation *operation,
                  FlatpakTransactionProgress  *progress,
                  gpointer                     user_data)
{
  Fixture *fixture = user_data;
  g_autoptr(FlatpakTransaction) install = NULL;
  g_autoptr(GError) error = NULL;

  fixture->starts++;
  if (fixture->installed_consumer ||
      (fixture->group_parent && fixture->starts < 2) ||
      (!fixture->group_parent && !g_str_equal (flatpak_transaction_operation_get_ref (operation), fixture->extension)))
    return;

  install = flatpak_transaction_new_for_installation (fixture->installation, NULL, &error);
  g_assert_no_error (error);
  flatpak_transaction_set_disable_related (install, TRUE);
  flatpak_transaction_add_install (install, fixture->remote, fixture->consumer, NULL, &error);
  g_assert_no_error (error);
  flatpak_transaction_run (install, NULL, &error);
  g_assert_no_error (error);
  fixture->installed_consumer = TRUE;
}

static gboolean
on_operation_error (FlatpakTransaction            *transaction,
                    FlatpakTransactionOperation   *operation,
                    const GError                  *error,
                    FlatpakTransactionErrorDetails details,
                    gpointer                       user_data)
{
  Fixture *fixture = user_data;

  const char *ref = flatpak_transaction_operation_get_ref (operation);
  g_assert_true (g_str_equal (ref, fixture->extension) || g_strcmp0 (ref, fixture->group_parent) == 0);
  g_assert_error (error, FLATPAK_ERROR, FLATPAK_ERROR_RUNTIME_USED);
  fixture->errors++;
  if (fixture->group_parent)
    g_assert_cmpuint (fixture->starts, ==, 2);
  return fixture->group_parent == NULL;
}

int
main (int argc, char **argv)
{
  g_autoptr(GError) error = NULL;
  g_autoptr(FlatpakInstallation) installation = flatpak_installation_new_user (NULL, &error);
  g_autoptr(FlatpakInstallation) system = NULL;
  g_autoptr(FlatpakTransaction) transaction = NULL;
  g_assert_no_error (error);
  g_assert_true (argc >= 5 && argc <= 7);
  Fixture fixture = { .installation = installation, .remote = argv[2], .consumer = argv[3], .extension = argv[4] };

  for (int i = 5; i < argc; i++)
    {
      if (g_str_equal (argv[i], "--group"))
        fixture.group_parent = argv[1];
      else
        {
          g_assert_cmpstr (argv[i], ==, "--system");
          system = flatpak_installation_new_system (NULL, &error);
          g_assert_no_error (error);
        }
    }
  transaction = flatpak_transaction_new_for_installation (system ? system : installation, NULL, &error);
  g_assert_no_error (error);
  flatpak_transaction_set_force_uninstall (transaction, TRUE);
  flatpak_transaction_add_uninstall (transaction, argv[1], &error);
  g_assert_no_error (error);
  g_signal_connect (transaction, "new-operation", G_CALLBACK (on_new_operation), &fixture);
  g_signal_connect (transaction, "operation-error", G_CALLBACK (on_operation_error), &fixture);
  flatpak_transaction_run (transaction, NULL, &error);
  if (fixture.group_parent)
    {
      g_assert_error (error, FLATPAK_ERROR, FLATPAK_ERROR_ABORTED);
      g_assert_cmpuint (fixture.errors, ==, fixture.starts);
    }
  else
    g_assert_no_error (error);
  g_assert_cmpuint (fixture.errors, >, 0);
  return 0;
}
