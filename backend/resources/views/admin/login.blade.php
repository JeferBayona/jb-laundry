<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>Admin Sign In — LaundryExpress POS SaaS</title>
    <script src="https://cdn.tailwindcss.com"></script>
</head>
<body class="bg-slate-900 min-h-screen flex items-center justify-center p-4">
    <div class="bg-white rounded-2xl shadow-xl w-full max-w-md p-8">
        <div class="text-xs font-bold uppercase tracking-wider text-sky-600">JB Technologies LLC</div>
        <h1 class="text-2xl font-bold text-slate-900 mt-1">LaundryExpress POS Admin Portal</h1>
        <p class="text-sm text-slate-500 mt-1">Authorized SaaS platform administrators only.</p>

        @if ($errors->any())
            <div class="mt-4 p-3 rounded-lg bg-rose-50 text-rose-700 text-sm border border-rose-200">
                {{ $errors->first() }}
            </div>
        @endif

        <form method="POST" action="{{ route('admin.login.submit') }}" class="mt-6 space-y-4">
            @csrf
            <div>
                <label class="block text-sm font-medium text-slate-700">Administrator Email</label>
                <input type="email" name="email" required class="mt-1 w-full rounded-lg border border-slate-300 px-3.5 py-2.5 text-sm focus:ring-2 focus:ring-sky-500 focus:outline-none" placeholder="admin@jbtechnologies.com">
            </div>
            <div>
                <label class="block text-sm font-medium text-slate-700">Password</label>
                <input type="password" name="password" required class="mt-1 w-full rounded-lg border border-slate-300 px-3.5 py-2.5 text-sm focus:ring-2 focus:ring-sky-500 focus:outline-none">
            </div>
            <button type="submit" class="w-full py-3 rounded-lg bg-sky-600 hover:bg-sky-700 text-white font-semibold text-sm">
                Sign In to Platform Console
            </button>
        </form>
    </div>
</body>
</html>
