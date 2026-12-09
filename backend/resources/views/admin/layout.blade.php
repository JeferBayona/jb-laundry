<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>LaundryExpress POS Cloud Admin — JB Technologies LLC</title>
    <script src="https://cdn.tailwindcss.com"></script>
</head>
<body class="bg-slate-50 text-slate-900 min-h-screen flex">
    <aside class="w-64 bg-slate-900 text-white flex flex-col justify-between shrink-0">
        <div>
            <div class="p-6 border-b border-slate-800">
                <div class="text-xs uppercase tracking-widest text-sky-400 font-semibold">JB Technologies LLC</div>
                <div class="text-xl font-bold mt-1">LaundryExpress POS SaaS</div>
                <div class="text-xs text-slate-400 mt-1">Platform Administration</div>
            </div>
            <nav class="p-4 space-y-1.5 text-sm font-medium">
                <a href="{{ route('admin.dashboard') }}" class="block px-4 py-2.5 rounded-lg hover:bg-slate-800 {{ request()->routeIs('admin.dashboard') ? 'bg-sky-600 text-white' : 'text-slate-300' }}">
                    Overview & Revenue
                </a>
                <a href="{{ route('admin.shops') }}" class="block px-4 py-2.5 rounded-lg hover:bg-slate-800 {{ request()->routeIs('admin.shops*') ? 'bg-sky-600 text-white' : 'text-slate-300' }}">
                    Laundry Businesses
                </a>
                <a href="{{ route('admin.subscriptions') }}" class="block px-4 py-2.5 rounded-lg hover:bg-slate-800 {{ request()->routeIs('admin.subscriptions*') ? 'bg-sky-600 text-white' : 'text-slate-300' }}">
                    Subscriptions & Plans
                </a>
                <a href="{{ route('admin.support') }}" class="block px-4 py-2.5 rounded-lg hover:bg-slate-800 {{ request()->routeIs('admin.support*') ? 'bg-sky-600 text-white' : 'text-slate-300' }}">
                    WhatsApp, Errors & Support
                </a>
            </nav>
        </div>
        <div class="p-4 border-t border-slate-800 text-xs text-slate-400">
            <div class="mb-2">Tenant Privacy Guard: <span class="text-emerald-400 font-semibold">Active</span></div>
            <form method="POST" action="{{ route('admin.logout') }}">
                @csrf
                <button type="submit" class="w-full text-left px-3 py-2 rounded bg-slate-800 hover:bg-slate-700 text-slate-200">
                    Sign Out
                </button>
            </form>
        </div>
    </aside>

    <main class="flex-1 p-8 overflow-y-auto">
        @if (session('status'))
            <div class="mb-6 p-4 rounded-xl bg-emerald-50 border border-emerald-200 text-emerald-800 text-sm font-medium">
                {{ session('status') }}
            </div>
        @endif
        @if ($errors->any())
            <div class="mb-6 p-4 rounded-xl bg-rose-50 border border-rose-200 text-rose-800 text-sm">
                <ul class="list-disc pl-5">
                    @foreach ($errors->all() as $err)
                        <li>{{ $err }}</li>
                    @endforeach
                </ul>
            </div>
        @endif

        @yield('content')
    </main>
</body>
</html>
