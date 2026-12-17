import Foundation

extension UICodeTabs {
    /// Verbatim authored EXAMPLES in the pinned showcase/CodeSection.tsx.
    public static let examples: [Tab] = [
        .init(
            label: "JavaScript",
            code: #"""
                const res = await fetch('https://api.example.com/v1/flows/run', {
                  method: 'POST',
                  headers: { Authorization: `Bearer ${process.env.API_KEY}` },
                  body: JSON.stringify({ flow: 'csv-import', file: 'orders-nov.csv' }),
                });
                const run = await res.json();
                console.log(run.id, run.status);
                """#, language: .js),
        .init(
            label: "Python",
            code: #"""
                import os, requests

                res = requests.post(
                    "https://api.example.com/v1/flows/run",
                    headers={"Authorization": f"Bearer {os.environ['API_KEY']}"},
                    json={"flow": "csv-import", "file": "orders-nov.csv"},
                )
                run = res.json()
                print(run["id"], run["status"])
                """#, language: .py),
        .init(
            label: "cURL",
            code: #"""
                curl https://api.example.com/v1/flows/run \
                  -H "Authorization: Bearer $API_KEY" \
                  -H "Content-Type: application/json" \
                  -d '{"flow": "csv-import", "file": "orders-nov.csv"}'
                """#, language: .sh),
        .init(
            label: "Response",
            code: #"""
                {
                  "id": "run_8f2k1",
                  "status": "running",
                  "steps": 6,
                  "started_at": "2026-11-07T09:30:00Z",
                  "retries": 3,
                  "dry_run": false
                }
                """#, language: .json),
    ]
}
