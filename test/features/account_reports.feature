@async @database @conn @account_reports
Feature: Confirmed members report accounts to an administrator queue
  As a confirmed member
  I want to report an account I can already see
  So that an administrator can look into it without me running a case

  Background:
    Given the following users exist:
      | email                   | role  | display_name       |
      | admin589@example.com    | admin | Admin Alex         |
      | owner589@example.com    | user  | Owner Olive        |
      | spam589@example.com     | user  | Crypto Kings Promo |
      | member589@example.com   | user  | Member Maya        |
      | outsider589@example.com | user  | Outsider Omar      |
    And a public group "Moderation Portland Elixir" exists with owner "owner589@example.com"
    And "spam589@example.com" is an organizer of "Moderation Portland Elixir"
    And "member589@example.com" is a member of "Moderation Portland Elixir"
    And the huddl "Elixir Hack Night" exists in group "Moderation Portland Elixir" hosted by "owner589@example.com"
    And "spam589@example.com" has RSVPed to "Elixir Hack Night"
    And "member589@example.com" has RSVPed to "Elixir Hack Night"

  @dashboard_administration @json_account_reports
  Scenario: Account administration is available through the dashboard only
    Given I am signed in as "admin589@example.com"
    Then the API offers member reporting without account administration
    And JSON:API offers report submission without administration

  Scenario: A member reports an account from who's going
    Given I am signed in as "member589@example.com"
    When I visit the huddl page for "Elixir Hack Night"
    Then the menu for "Crypto Kings Promo" offers "Report account"
    When I choose "Report account" from the menu for "Crypto Kings Promo"
    And I confirm with "Report account"
    Then I should see "Say what's wrong."
    And there are no reports about "spam589@example.com"
    When I choose "Spam or scam"
    And I fill in "Details" with "Posts coin listings in every thread"
    And I confirm with "Report account"
    Then I should see "Thanks—we've received your report."
    And "member589@example.com" has an open report about "spam589@example.com" for "spam" saying "Posts coin listings in every thread"
    And only huddlz staff are emailed about the report

  @json_account_reports
  Scenario: A member submits a report through JSON:API and retries through either API
    Given I am signed in as "member589@example.com"
    When I report "spam589@example.com" for "other" saying "Repeated advertising" through JSON:API
    Then the JSON:API report is accepted
    And "member589@example.com" has an open report about "spam589@example.com" for "other" saying "Repeated advertising"
    Given I use an API key to submit reports
    When I report "spam589@example.com" for "spam" saying "A retry" through JSON:API
    Then the JSON:API report is accepted
    When I report "spam589@example.com" through the API
    Then the report is accepted
    And there is exactly 1 report about "spam589@example.com"
    And "member589@example.com" has an open report about "spam589@example.com" for "other" saying "Repeated advertising"
    And only huddlz staff are emailed about the report

  @json_account_reports
  Scenario: JSON:API requires a reason but details are optional
    Given I am signed in as "member589@example.com"
    When I report "spam589@example.com" for "" saying "" through JSON:API
    Then JSON:API asks for a report reason
    And there are no reports about "spam589@example.com"
    When I report "spam589@example.com" for "spam" saying "" through JSON:API
    Then the JSON:API report is accepted
    And there is exactly 1 report about "spam589@example.com"

  @json_account_reports
  Scenario: Visitors cannot submit reports through JSON:API
    When I report "spam589@example.com" for "spam" saying "" through JSON:API
    Then the JSON:API report is refused
    And there are no reports about "spam589@example.com"

  Scenario: Reporting again while a report is open adds nothing
    Given "member589@example.com" has reported "spam589@example.com" for "spam"
    And I am signed in as "member589@example.com"
    When I visit the group page for "Moderation Portland Elixir"
    And I choose "Report account" from the menu for "Crypto Kings Promo"
    And I choose "Something else"
    And I confirm with "Report account"
    Then I should see "Thanks—we've received your report."
    And there is exactly 1 report about "spam589@example.com"
    When I report "spam589@example.com" through the API
    Then the report is accepted
    And there is exactly 1 report about "spam589@example.com"

  Scenario: huddlz staff hear about an account once until it's handled, and once more if it's a threat
    Given "member589@example.com" has reported "spam589@example.com" for "spam"
    When "owner589@example.com" has reported "spam589@example.com" for "harassment"
    Then "admin589@example.com" has been told 1 time that an account was reported
    When "outsider589@example.com" is a member of "Moderation Portland Elixir"
    And "outsider589@example.com" has reported "spam589@example.com" for "threat"
    Then "admin589@example.com" has been told 2 times that an account was reported
    When "member589@example.com" has reported "spam589@example.com" for "threat"
    Then "admin589@example.com" has been told 2 times that an account was reported

  Scenario: huddlz staff hear once more when a third person's report pauses the chat
    Given "outsider589@example.com" is a member of "Moderation Portland Elixir"
    And "member589@example.com" has reported "spam589@example.com" for "spam"
    And "owner589@example.com" has reported "spam589@example.com" for "spam"
    When "outsider589@example.com" has reported "spam589@example.com" for "spam"
    Then "admin589@example.com" has been told 2 times that an account was reported
    And "admin589@example.com" is told by email and in their inbox that 3 people's reports paused a chat

  Scenario: Every threat is a report of its own
    Given "member589@example.com" has reported "spam589@example.com" for "spam" saying "Coin listings"
    When "member589@example.com" has reported "spam589@example.com" for "threat" saying "Says they know where I park"
    And "member589@example.com" has reported "spam589@example.com" for "threat" saying "Says they'll wait for me"
    When I am signed in as "admin589@example.com"
    And I visit "/admin/reports"
    And I click "Review"
    Then I should see "Coin listings"
    And I should see "Says they know where I park"
    And I should see "Says they'll wait for me"

  Scenario: The organizer roster offers reporting alongside membership actions
    Given I am signed in as "owner589@example.com"
    When I open the organizer roster for "Moderation Portland Elixir"
    Then the menu for "Crypto Kings Promo" offers "Demote to member"
    And the menu for "Crypto Kings Promo" offers "Report account"
    And there is no menu for "Owner Olive"

  @json_account_reports
  Scenario: Only confirmed members who can already see the account may report it
    Given "member589@example.com" has not confirmed their address
    And I am signed in as "member589@example.com"
    When I visit the huddl page for "Elixir Hack Night"
    Then there is no menu for "Crypto Kings Promo"
    When I report "spam589@example.com" through the API
    Then the report is refused
    When I report "spam589@example.com" for "spam" saying "" through JSON:API
    Then the JSON:API report is refused
    Given I am signed in as "outsider589@example.com"
    When I report "spam589@example.com" through the API
    Then the report is refused
    When I report "spam589@example.com" for "spam" saying "" through JSON:API
    Then the JSON:API report is refused
    And there are no reports about "spam589@example.com"

  @json_account_reports
  Scenario: Nobody reports themselves, and administrators use their own controls
    Given I am signed in as "member589@example.com"
    When I visit the huddl page for "Elixir Hack Night"
    Then there is no menu for "Member Maya"
    When I report "member589@example.com" through the API
    Then the report is refused
    When I report "member589@example.com" for "spam" saying "" through JSON:API
    Then the JSON:API report is refused
    Given "admin589@example.com" is a member of "Moderation Portland Elixir"
    And I am signed in as "admin589@example.com"
    When I visit the group page for "Moderation Portland Elixir"
    Then there is no menu for "Crypto Kings Promo"

  Scenario: Reports are for administrators only and never reach the reported person
    Given "member589@example.com" has reported "spam589@example.com" for "spam" saying "Posts coin listings in every thread"
    And I am signed in as "spam589@example.com"
    When I read the reports through the API
    Then no reports are returned
    When I visit "/notifications"
    Then I should not see "report"
    And "spam589@example.com" is not suspended
    Given I am signed in as "owner589@example.com"
    When I read the reports through the API
    Then no reports are returned
    When I visit "/admin/reports"
    Then I should not see "Posts coin listings in every thread"

  Scenario: An administrator suspends someone once, however many reports there are
    Given "member589@example.com" has reported "spam589@example.com" for "spam" saying "Posts coin listings in every thread" from the huddl "Elixir Hack Night"
    And "owner589@example.com" has reported "spam589@example.com" for "harassment" saying "Calls people names"
    And I am signed in as "admin589@example.com"
    When I visit "/admin/reports"
    Then "Crypto Kings Promo" is listed once with "2 reports"
    When I click "Review"
    Then I should see "Posts coin listings in every thread"
    And I should see "Spam or scam"
    And I should see "Member Maya"
    And I should see "Elixir Hack Night"
    And I should see "Calls people names"
    When I click "Suspend account" in the review card
    And I confirm with "Suspend account"
    Then I should see "Crypto Kings Promo is suspended, and the reports about them are handled."
    And "spam589@example.com" is suspended
    And I should see "Nothing to review."
    And the reports about "spam589@example.com" are handled by "admin589@example.com"
    When I click "Handled"
    Then "Crypto Kings Promo" is listed under "Handled"

  Scenario: An administrator closes the reports about someone who did nothing wrong
    Given "member589@example.com" has reported "spam589@example.com" for "spam"
    And "owner589@example.com" has reported "spam589@example.com" for "other"
    And I am signed in as "admin589@example.com"
    When I visit "/admin/reports"
    And I choose "Mark handled" from the menu for "Crypto Kings Promo"
    Then I should see "The reports about Crypto Kings Promo are handled."
    And I should see "Nothing to review."
    And the reports about "spam589@example.com" are handled by "admin589@example.com"
    But "spam589@example.com" is not suspended

  Scenario: Deleting a reported account keeps its inbox closed until the report is handled
    Given "member589@example.com" has reported "spam589@example.com" for "spam"
    And the user "spam589@example.com" has password "Password123!"
    And "spam589@example.com" is signed in to the app with password "Password123!"
    When "spam589@example.com" deletes their account in the app with password "Password123!"
    And I sign up as "spam589+again@example.com"
    And I open the confirmation link sent to "spam589+again@example.com"
    And I click "Confirm my email"
    Then I should see "This email address can't be used on huddlz."
    And "spam589+again@example.com" is still unconfirmed
    Given I am signed in as "admin589@example.com"
    When I visit "/admin/reports"
    And I click "Review"
    Then I should see "Their inbox cannot join again while a report is open"
    When I click "Mark handled" in the review card
    And I open that confirmation link again
    And I click "Confirm my email"
    Then "spam589+again@example.com" is confirmed

  Scenario: Suspending a deleted account keeps the person out
    Given "member589@example.com" has reported "spam589@example.com" for "spam"
    And the user "spam589@example.com" has password "Password123!"
    And "spam589@example.com" is signed in to the app with password "Password123!"
    And "spam589@example.com" deletes their account in the app with password "Password123!"
    And I am signed in as "admin589@example.com"
    When I visit "/admin/reports"
    And I click "Review"
    And I click "Suspend account" in the review card
    And I fill in "Reason" with "Coin listings"
    And I confirm with "Suspend account"
    Then I should see "Nothing to review."
    When I sign up as "spam589@example.com"
    And I open the confirmation link sent to "spam589@example.com"
    And I click "Confirm my email"
    Then I should see "This email address can't be used on huddlz."
    And "spam589@example.com" is still unconfirmed

  Scenario: A report that has expired does not hold a deleted account's inbox
    Given "member589@example.com" reported "spam589@example.com" for "spam" two years ago
    And the user "spam589@example.com" has password "Password123!"
    And "spam589@example.com" is signed in to the app with password "Password123!"
    When "spam589@example.com" deletes their account in the app with password "Password123!"
    And I sign up as "spam589@example.com"
    And I open the confirmation link sent to "spam589@example.com"
    And I click "Confirm my email"
    Then "spam589@example.com" is confirmed

  Scenario: Deleting an account that never confirmed its address holds nobody's inbox
    Given "member589@example.com" has reported "spam589@example.com" for "spam"
    And "spam589@example.com" has not confirmed their address
    And the user "spam589@example.com" has password "Password123!"
    And "spam589@example.com" is signed in to the app with password "Password123!"
    When "spam589@example.com" deletes their account in the app with password "Password123!"
    And I sign up as "spam589@example.com"
    And I open the confirmation link sent to "spam589@example.com"
    And I click "Confirm my email"
    Then "spam589@example.com" is confirmed

  Scenario: The queue shows where a report came from only within the administrator's ordinary access
    Given a private group "Moderation Quiet Circle" exists with owner "spam589@example.com"
    And "member589@example.com" is a member of "Moderation Quiet Circle"
    And "member589@example.com" has reported "spam589@example.com" for "other" from the group "Moderation Quiet Circle"
    And I am signed in as "admin589@example.com"
    When I visit "/admin/reports"
    Then "Crypto Kings Promo" is listed under "Open"
    And I should see "Something else"
    And I should see "a group you cannot open"
    And I should not see "Moderation Quiet Circle"

  Scenario: A report expires after two years while the suspension stays
    Given "member589@example.com" reported "spam589@example.com" for "spam" two years ago
    And "admin589@example.com" suspends "spam589@example.com" for "Spam"
    And I am signed in as "admin589@example.com"
    When I visit "/admin/reports"
    Then I should see "Nothing to review"
    And "spam589@example.com" is suspended
    When I read the reports through the API
    Then no reports are returned

  @public_organizer_report
  Scenario: A confirmed visitor reports a public organizer without joining or RSVPing
    Given I am signed in as "outsider589@example.com"
    When I visit the huddl page for "Elixir Hack Night"
    Then I should see "RSVP to see who's going."
    When I choose "Report account" from the menu for "Owner Olive"
    And I choose "Spam or scam"
    And I confirm with "Report account"
    Then I should see "Thanks—we've received your report."
    And there is exactly 1 report about "owner589@example.com"
    When I report "owner589@example.com" through the API
    Then the report is accepted
    When I report "owner589@example.com" for "spam" saying "" through JSON:API
    Then the JSON:API report is accepted

  Scenario: Someone reported again after being handled shows as still open
    Given "member589@example.com" has reported "spam589@example.com" for "spam"
    And I am signed in as "admin589@example.com"
    When I visit "/admin/reports"
    And I choose "Mark handled" from the menu for "Crypto Kings Promo"
    And "owner589@example.com" has reported "spam589@example.com" for "harassment"
    And I click "Handled"
    Then "Crypto Kings Promo" is listed once with "1 still open"

  @reopen_report
  Scenario: An administrator reopens an accidentally handled report
    Given "member589@example.com" has reported "spam589@example.com" for "spam"
    And I am signed in as "admin589@example.com"
    When I visit "/admin/reports"
    And I choose "Mark handled" from the menu for "Crypto Kings Promo"
    And I click "Handled"
    And I click "Review"
    And I click "Reopen" in the review card
    Then I should see "Report reopened"
    And "Crypto Kings Promo" is listed under "Open"

  @account_report_navigation
  Scenario: Account review leads to only that account's reports
    Given "member589@example.com" has reported "spam589@example.com" for "spam" saying "Repeated coin advertisements"
    And "member589@example.com" has reported "owner589@example.com" for "other" saying "An unrelated concern"
    And "admin589@example.com" suspends "spam589@example.com" for "Spam"
    And "admin589@example.com" suspends "owner589@example.com" for "Something else"
    And I am signed in as "admin589@example.com"
    When I visit "/admin/users?scope=suspended&q=spam589@example.com"
    And I click "Review"
    And I click "Reports about them"
    Then I should see "Repeated coin advertisements"
    But I should not see "An unrelated concern"
    When I click "All reports"
    And I click "Handled"
    Then I should see "An unrelated concern"

  @suspended_report_controls
  Scenario: A suspended account cannot be suspended again from Reports
    Given "member589@example.com" has reported "spam589@example.com" for "spam"
    And "admin589@example.com" suspends "spam589@example.com" for "Spam"
    And I am signed in as "admin589@example.com"
    When I visit "/admin/reports"
    And I click "Handled"
    And I click "Review"
    And I click "Reopen" in the review card
    Then "Crypto Kings Promo" is listed under "Open"
    And I should not see "Suspend account"
    But I should see "Mark handled"
