using System;
using System.Threading;
using System.Windows;
using AntigravityQuotaWidget.Services;

namespace AntigravityQuotaWidget
{
    public partial class App : Application
    {
        private Mutex? _singleInstanceMutex;

        protected override void OnStartup(StartupEventArgs e)
        {
            base.OnStartup(e);

            _singleInstanceMutex = new Mutex(
                initiallyOwned: true,
                name: "AntigravityQuotaWidget_SingleInstance_Mutex",
                createdNew: out bool createdNew);

            if (!createdNew)
            {
                Shutdown();
                return;
            }

            SettingsStore.UpdateLegacyAutoStartPath();
            var mainWindow = new MainWindow();
            MainWindow = mainWindow;
            mainWindow.Show();
        }

        protected override void OnExit(ExitEventArgs e)
        {
            try
            {
                _singleInstanceMutex?.ReleaseMutex();
                _singleInstanceMutex?.Dispose();
            }
            catch
            {
                // Ignore mutex disposal errors during exit.
            }

            base.OnExit(e);
        }
    }
}
